import Darwin
import Foundation

enum TrackpadHaptics {
    enum Tap: Int32 {
        case light = 4
        case medium = 5
        case firm = 6
    }

    private struct ActuatorAPI {
        let devices: @convention(c) () -> Unmanaged<CFArray>?
        let isBuiltIn: @convention(c) (UnsafeRawPointer) -> Bool
        let getID: @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
        let create: @convention(c) (UInt64) -> UnsafeRawPointer?
        let open: @convention(c) (UnsafeRawPointer, UInt32) -> Int32
        let actuate: @convention(c) (UnsafeRawPointer, Int32, UInt32, Float, Float) -> Int32
        let close: @convention(c) (UnsafeRawPointer) -> Int32

        init?() {
            // AppKit cannot select a trackpad explicitly for a keyboard event.
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let framework = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
            guard let devices = dlsym(framework, "MTDeviceCreateList"),
                  let isBuiltIn = dlsym(framework, "MTDeviceIsBuiltIn"),
                  let getID = dlsym(framework, "MTDeviceGetDeviceID"),
                  let create = dlsym(framework, "MTActuatorCreateFromDeviceID"),
                  let open = dlsym(framework, "MTActuatorOpen"),
                  let actuate = dlsym(framework, "MTActuatorActuate"),
                  let close = dlsym(framework, "MTActuatorClose") else {
                dlclose(framework)
                return nil
            }
            self.devices = unsafeBitCast(devices, to: type(of: self.devices))
            self.isBuiltIn = unsafeBitCast(isBuiltIn, to: type(of: self.isBuiltIn))
            self.getID = unsafeBitCast(getID, to: type(of: self.getID))
            self.create = unsafeBitCast(create, to: type(of: self.create))
            self.open = unsafeBitCast(open, to: type(of: self.open))
            self.actuate = unsafeBitCast(actuate, to: type(of: self.actuate))
            self.close = unsafeBitCast(close, to: type(of: self.close))
        }
    }

    private static let api = ActuatorAPI()
    @MainActor
    static func playBuiltInTap(_ tap: Tap) -> Bool {
        guard UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["com.apple.trackpad.forceClick"] as? Bool == true,
              let api, let devices = api.devices()?.takeRetainedValue() else { return false }
        for index in 0..<CFArrayGetCount(devices) {
            guard let device = CFArrayGetValueAtIndex(devices, index), api.isBuiltIn(device) else { continue }
            var id: UInt64 = 0
            guard api.getID(device, &id) == 0, id != 0, let actuator = api.create(id) else { continue }
            defer { Unmanaged<AnyObject>.fromOpaque(actuator).release() }
            guard api.open(actuator, 0) == 0 else { continue }
            defer { _ = api.close(actuator) }
            if api.actuate(actuator, tap.rawValue, 0, 0, 0) == 0 { return true }
        }
        return false
    }
}
