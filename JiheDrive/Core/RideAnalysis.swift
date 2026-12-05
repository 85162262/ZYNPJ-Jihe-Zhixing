import Foundation

/// 骑行行为分析：把 ridetrack_v2 的轨迹补成官方「骑行分析」同口径的急刹 / 压弯次数。
///
/// 参数与 SpeedHunter-iOS 的 `ZeehoRideFill.js` 保持一致：
/// - 急刹：逐段平均减速度，V_MIN=15km/h、A_MIN=1.20m/s²、A_MAX=5.0m/s²、10 秒内合并；
/// - 压弯：航向角三点平滑 + 同向累计转角，V_MIN=20、V_MAX=80、CUM_MIN=50°、CUM_CAP=90°、
///   单段距离 ≥6m、整趟 ≥3km 才计入。
///
/// 服务端已经下发非零值的行程（AE7 等原生统计车型）直接沿用，不用 GPS 近似值覆盖车机 IMU；
/// 只有服务端给 0 的行程才用轨迹估算，并在界面上标注「轨迹估算」。
enum RideAnalysis {

    private enum Config {
        // 急刹
        static let brakeSpeedMin: Double = 15
        static let brakeAccelMin: Double = 1.20
        static let brakeAccelMax: Double = 5.0
        static let brakeMergeSeconds: TimeInterval = 10
        static let gapMaxSeconds: TimeInterval = 25

        // 压弯
        static let bendSpeedMin: Double = 20
        static let bendSpeedMax: Double = 80
        static let bendSeedDegrees: Double = 5
        static let bendStepMaxDegrees: Double = 45
        static let bendCumMinDegrees: Double = 50
        static let bendCumCapDegrees: Double = 90
        static let bendMinKilometers: Double = 3.0
        static let bendSegmentDistanceMin: Double = 6
    }

    private struct Sample {
        let coordinate: Coordinate
        let speed: Double
        let time: TimeInterval
    }

    private struct BrakeHit {
        let time: TimeInterval
        let accel: Double
    }

    private struct BendRun {
        var start: Int
        var end: Int
        var cumulative: Double
        var sign: Int
    }

    /// 给一条行程补齐缺失的急刹 / 压弯。服务端已有值不覆盖。
    static func enrich(_ track: RideTrack) -> RideTrack {
        guard track.points.count >= 2,
              track.speedSamples.count == track.points.count,
              track.timestamps.count == track.points.count else {
            return track
        }

        let samples = track.points.indices.map {
            Sample(
                coordinate: track.points[$0],
                speed: track.speedSamples[$0],
                time: track.timestamps[$0]
            )
        }

        var result = track
        if result.brakeTimes <= 0 {
            let estimated = countBrakes(samples)
            if estimated > 0 {
                result.brakeTimes = estimated
                result.brakeTimesEstimated = true
            }
        }
        if result.bendTimes <= 0 {
            let estimated = countBends(samples)
            if estimated > 0 {
                result.bendTimes = estimated
                result.bendTimesEstimated = true
            }
        }
        return result
    }

    // MARK: - 急刹

    private static func countBrakes(_ samples: [Sample]) -> Int {
        guard samples.count >= 2 else { return 0 }

        var hits: [BrakeHit] = []
        for index in 0..<(samples.count - 1) {
            let dt = samples[index + 1].time - samples[index].time
            guard dt > 0, dt <= Config.gapMaxSeconds else { continue }
            guard samples[index].speed >= Config.brakeSpeedMin else { continue }

            let accel = (samples[index + 1].speed - samples[index].speed) / 3.6 / dt
            guard accel <= -Config.brakeAccelMin, accel >= -Config.brakeAccelMax else { continue }

            let time = samples[index + 1].time
            if let last = hits.last, time - last.time <= Config.brakeMergeSeconds {
                // 同一脚刹车只取减速度最大的那一段
                if accel < last.accel {
                    hits[hits.count - 1] = BrakeHit(time: time, accel: accel)
                }
            } else {
                hits.append(BrakeHit(time: time, accel: accel))
            }
        }
        return hits.count
    }

    // MARK: - 压弯

    private static func countBends(_ samples: [Sample]) -> Int {
        let count = samples.count
        guard count >= 4 else { return 0 }

        // 整趟不足 3km 不参与压弯统计，避免小区内挪车被算成压弯
        let routeMeters = (0..<(count - 1)).reduce(0.0) {
            $0 + distanceMeters(samples[$1].coordinate, samples[$1 + 1].coordinate)
        }
        guard routeMeters >= Config.bendMinKilometers * 1000 else { return 0 }

        // 1) 每一段的航向；距离过短 / 时间断档的段记为 NaN
        var headings = Array(repeating: Double.nan, count: count - 1)
        for index in 0..<(count - 1) {
            let distance = distanceMeters(samples[index].coordinate, samples[index + 1].coordinate)
            let dt = samples[index + 1].time - samples[index].time
            guard distance >= Config.bendSegmentDistanceMin,
                  dt > 0,
                  dt <= Config.gapMaxSeconds else { continue }
            headings[index] = bearing(samples[index].coordinate, samples[index + 1].coordinate)
        }

        // 2) 三点圆均值平滑，压掉 GPS 锯齿
        var smoothed = Array(repeating: Double.nan, count: count - 1)
        for index in 0..<(count - 1) {
            guard !headings[index].isNaN else { continue }
            let previous = index > 0 && !headings[index - 1].isNaN ? headings[index - 1] : nil
            let current = headings[index]
            let next = index < count - 2 && !headings[index + 1].isNaN ? headings[index + 1] : nil

            if let previous, let next {
                smoothed[index] = midAngle(midAngle(previous, current), next)
            } else if let previous {
                smoothed[index] = midAngle(previous, current)
            } else if let next {
                smoothed[index] = midAngle(current, next)
            } else {
                smoothed[index] = current
            }
        }

        // 3) 逐点判断是否处于转弯中
        var turning = Array(repeating: false, count: count)
        var deltaHeading = Array(repeating: 0.0, count: count)
        var direction = Array(repeating: 0, count: count)

        for index in 1..<(count - 1) {
            guard !smoothed[index - 1].isNaN, !smoothed[index].isNaN else { continue }
            let delta = angleDifference(smoothed[index - 1], smoothed[index])
            deltaHeading[index] = delta

            let speed = max(samples[index - 1].speed, samples[index].speed)
            guard speed >= Config.bendSpeedMin, speed <= Config.bendSpeedMax else { continue }
            guard abs(delta) < Config.bendStepMaxDegrees else { continue }
            guard abs(delta) >= Config.bendSeedDegrees else { continue }

            turning[index] = true
            direction[index] = delta > 0 ? 1 : -1
        }

        // 4) 把连续同向的转角合并成一段
        var runs: [BendRun] = []
        var current: BendRun?
        for index in 1..<(count - 1) {
            if turning[index] {
                if current == nil {
                    current = BendRun(
                        start: index,
                        end: index,
                        cumulative: 0,
                        sign: direction[index]
                    )
                }
                if var active = current, active.sign == direction[index] {
                    active.end = index
                    active.cumulative += abs(deltaHeading[index])
                    current = active
                } else {
                    if let finished = current { runs.append(finished) }
                    current = BendRun(
                        start: index,
                        end: index,
                        cumulative: abs(deltaHeading[index]),
                        sign: direction[index]
                    )
                }
            } else if let finished = current {
                runs.append(finished)
                current = nil
            }
        }
        if let finished = current { runs.append(finished) }

        // 5) 角度、速度、时长过滤后计数
        var bendCount = 0
        var lastEnd = -9999
        var lastSign = 0

        for run in runs {
            guard run.cumulative >= Config.bendCumMinDegrees,
                  run.cumulative <= Config.bendCumCapDegrees else { continue }

            let maxSpeed = (run.start...run.end).reduce(0.0) {
                max($0, samples[$1].speed)
            }
            guard maxSpeed <= Config.bendSpeedMax else { continue }

            // 相邻同向段间隔为 0 时合并；当前参数下等价于不合并
            if run.sign == lastSign, run.start - lastEnd <= 0 {
                lastEnd = run.end
                continue
            }

            bendCount += 1
            lastEnd = run.end
            lastSign = run.sign
        }
        return bendCount
    }

    // MARK: - 几何

    private static func distanceMeters(_ from: Coordinate, _ to: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = from.latitude * .pi / 180
        let lat2 = to.latitude * .pi / 180
        let deltaLat = (to.latitude - from.latitude) * .pi / 180
        let deltaLon = (to.longitude - from.longitude) * .pi / 180

        let a = sin(deltaLat / 2) * sin(deltaLat / 2)
            + cos(lat1) * cos(lat2) * sin(deltaLon / 2) * sin(deltaLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return earthRadius * c
    }

    /// 返回 -180°…180°，正方向为顺时针
    private static func bearing(_ from: Coordinate, _ to: Coordinate) -> Double {
        let lat1 = from.latitude * .pi / 180
        let lat2 = to.latitude * .pi / 180
        let deltaLon = (to.longitude - from.longitude) * .pi / 180

        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        return atan2(y, x) * 180 / .pi
    }

    private static func angleDifference(_ from: Double, _ to: Double) -> Double {
        var value = to - from
        while value > 180 { value -= 360 }
        while value < -180 { value += 360 }
        return value
    }

    private static func midAngle(_ from: Double, _ to: Double) -> Double {
        from + angleDifference(from, to) / 2
    }
}

extension RideTrack {
    /// 极速：服务端字段优先，缺失时取轨迹采样峰值
    var peakSpeedValue: Double {
        if let maxSpeed, maxSpeed > 0 { return maxSpeed }
        return speedSamples.max() ?? 0
    }

    /// 均速：优先按里程 / 时长，时长异常时退回速度采样均值
    var averageSpeedValue: Double {
        let hours = Double(durationMinutes) / 60
        if hours > 0.02, mileage > 0 { return mileage / hours }
        let valid = speedSamples.filter { $0 > 0.5 }
        guard !valid.isEmpty else { return 0 }
        return valid.reduce(0, +) / Double(valid.count)
    }

    /// 是否有任意一项行为数据
    var hasRideEvents: Bool {
        accelTimes > 0 || brakeTimes > 0 || bendTimes > 0
    }
}
