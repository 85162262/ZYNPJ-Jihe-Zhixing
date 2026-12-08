import Foundation

/// 设置页「赞赏作者」入口保留的常量。原版完整赞赏名单页依赖 CarWithin 的 UIKit 页面，
/// 合并到 ZYNPJ 后只保留支付宝入口，避免把整套赞赏 UI 拖进来。
enum DeveloperSupport {
    static let email = "hl8380@qq.com"
    static let alipay = URL(string: "https://qr.alipay.com/fkx19983vz7heydpdntaz7d")!
    /// 更新发布页：GitHub Releases 的 latest 跳转，永远落在最新一版。
    static let releases = URL(string: "https://github.com/85162262/ZYNPJ-Jihe-Zhixing/releases/latest")!
}
