import UIKit

/// 设备标识，随 BFF 请求以 `X-Device-ID` 头发送。
struct DeviceIDProvider: Sendable {
    var id: String {
        UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
    }
}
