import os

/// Read with: log stream --predicate 'subsystem == "dev.local.LightBox"' --level debug
enum Log {
    static let app = Logger(subsystem: "dev.local.LightBox", category: "app")
    static let scan = Logger(subsystem: "dev.local.LightBox", category: "scan")
    static let capture = Logger(subsystem: "dev.local.LightBox", category: "capture")
    static let click = Logger(subsystem: "dev.local.LightBox", category: "click")
}
