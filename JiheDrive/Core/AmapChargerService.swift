import Foundation

struct ChargerStation: Identifiable, Hashable {
    let id: String
    let name: String
    let address: String
    let longitude: Double
    let latitude: Double
    let distanceMeters: Int
    let type: String
    let priceText: String?
    let openTime: String?
    let rating: Double?

    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    var distanceText: String {
        if distanceMeters >= 1000 {
            return String(format: "%.1f km", Double(distanceMeters) / 1000)
        }
        return "\(distanceMeters) m"
    }
}

enum ChargerCategory: String, CaseIterable, Identifiable {
    case all = "全部"
    case dcFast = "汽车直流快充"
    case acSlow = "交流慢充"
    case combo = "交直流一体"
    case fiftyVolt = "50V 起充直流"
    case twoWheel = "小区路边两轮"

    var id: String { rawValue }

    func matches(_ station: ChargerStation) -> Bool {
        let text = (station.name + " " + station.address + " " + station.type).uppercased()
        let fast = text.contains("快充") || text.contains("直流") || text.contains("超充") || text.contains("超级充")
        let slow = text.contains("慢充") || text.contains("交流")
        switch self {
        case .all:
            return true
        case .dcFast:
            return fast && !slow
        case .acSlow:
            return slow && !fast
        case .combo:
            return fast && slow
        case .fiftyVolt:
            return ["50V", "48V", "60V", "72V"].contains { text.contains($0) }
        case .twoWheel:
            return ["两轮", "电瓶", "自行车", "摩托车", "小区", "路边"].contains { text.contains($0) }
        }
    }
}

enum AmapChargerService {
    enum ServiceError: LocalizedError {
        case badKey(String)
        case noLocation
        case network(String)
        case parse

        var errorDescription: String? {
            switch self {
            case .badKey(let message): return "高德 Key 不可用：\(message)"
            case .noLocation: return "车辆还没有上报定位，无法搜索附近充电桩"
            case .network(let message): return message
            case .parse: return "高德返回的数据格式无法解析"
            }
        }
    }

    static func search(
        center: Coordinate,
        radius: Int = 3000,
        key: String = ChargeCenterStore.amapKey()
    ) async throws -> [ChargerStation] {
        guard center.latitude != 0, center.longitude != 0 else { throw ServiceError.noLocation }
        var components = URLComponents(string: "https://restapi.amap.com/v3/place/around")
        components?.queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "location", value: String(format: "%.6f,%.6f", center.longitude, center.latitude)),
            URLQueryItem(name: "radius", value: "\(radius)"),
            URLQueryItem(name: "types", value: "011100"),
            URLQueryItem(name: "offset", value: "25"),
            URLQueryItem(name: "page", value: "1"),
            URLQueryItem(name: "extensions", value: "all"),
        ]
        guard let url = components?.url else { throw ServiceError.parse }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(from: url)
        } catch {
            throw ServiceError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ServiceError.network("HTTP \(http.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ServiceError.parse
        }
        let status = "\(json["status"] ?? "")"
        guard status == "1" else {
            throw ServiceError.badKey("\(json["info"] ?? "未知错误") (\(json["infocode"] ?? ""))")
        }
        guard let pois = json["pois"] as? [[String: Any]] else { return [] }

        return pois.compactMap { poi in
            guard let location = text(poi["location"]),
                  let comma = location.firstIndex(of: ",") else { return nil }
            let lngText = String(location[location.startIndex..<comma])
            let latText = String(location[location.index(after: comma)...])
            guard let lng = Double(lngText), let lat = Double(latText) else { return nil }
            let name = text(poi["name"]) ?? "充电站"
            let address = text(poi["address"]) ?? ""
            let distance = Int(text(poi["distance"]) ?? "") ?? 0
            let type = text(poi["type"]) ?? ""
            let biz = poi["biz_ext"] as? [String: Any] ?? [:]
            let price = priceText(biz["cost"])
            let open = text(biz["open_time"]) ?? text(biz["opentime2"])
            let rating = Double(text(biz["rating"]) ?? "")
            return ChargerStation(
                id: text(poi["id"]) ?? "\(name)-\(lng)-\(lat)",
                name: name,
                address: address,
                longitude: lng,
                latitude: lat,
                distanceMeters: distance,
                type: type,
                priceText: price,
                openTime: open,
                rating: rating
            )
        }
        .sorted { $0.distanceMeters < $1.distanceMeters }
    }

    private static func text(_ raw: Any?) -> String? {
        if let value = raw as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let value = raw as? NSNumber { return value.stringValue }
        return nil
    }

    private static func priceText(_ raw: Any?) -> String? {
        if let value = text(raw) { return value }
        if let array = raw as? [Any] {
            let values = array.compactMap { text($0) }
            return values.isEmpty ? nil : values.joined(separator: " / ")
        }
        return nil
    }
}
