import Foundation
import TailRoveCore
#if !CORE_STANDALONE
import XCTest

final class CoreTests: XCTestCase {
    func testPublicAPI() throws { try Contract.check() }
}
#else
@main enum CoreChecks {
    static func main() throws {
        try Contract.check()
        print("TailRoveCore public signaling, display, media and input checks passed")
    }
}
#endif

private enum Contract {
    private static func input262() throws {
        let p = Point(x: 1, y: 2)
        let q = Point(x: 3, y: 4)
        let two = Wire.touch(epoch: 7, sequence: 1, contacts: [2: (1, q), 0: (1, p)])
        let max = Dictionary(uniqueKeysWithValues: (0..<10).map { ($0, (UInt8(2), p)) })
        guard two == Data([10,7,1,0,65,0,0,0,1,0,2,0,3,0,4,0]),
              Wire.touch(epoch: 7, sequence: 2, contacts: [:]) == Data([10,7,2,0,0,0,0,0]),
              Wire.touch(epoch: 255, sequence: 65535, contacts: max)?.count == 48,
              Wire.touch(epoch: 0, sequence: 0, contacts: [:]) == nil,
              Wire.touch(epoch: 1, sequence: 0, contacts: [10:(1,p)]) == nil,
              Wire.touch(epoch: 1, sequence: 0, contacts: [-1:(1,p)]) == nil,
              Wire.touch(epoch: 1, sequence: 0, contacts: [0:(5,p)]) == nil,
              Wire.touchCapability(Data([25,1,7]))?.epoch == 7,
              Wire.touchCapability(Data([25,0,0]))?.enabled == false,
              Wire.touchCapability(Data([25,1,0])) == nil,
              Wire.touchCapability(Data([25,2,1])) == nil,
              Wire.touchCapability(Data([25,0])) == nil,
              Wire.touchCapability(Data([25,1,7,0])) == nil else { throw ViewerError("Native touch contract") }
        for (extra, enabled) in [("",false), (",\"nativeTouch\":true",false),
                                 (",\"nativeTouch\":true,\"touchEpoch\":-1",false),
                                 (",\"nativeTouch\":true,\"touchEpoch\":7",true)] {
            let json = "{\"sessionID\":\"id\",\"sdp\":\"s\"\(extra)}"
            let answer = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
            guard (answer.nativeTouch == true) == enabled else { throw ViewerError("Touch negotiation") }
        }
        guard [nil,"2.5.1","2.6.1","2.6.2-rc.1","2.06.2","2.6.2.1","bogus"].allSatisfy({ !Wire.supportsInput262($0) }),
              ["2.6.2","2.10.0","3.0.0"].allSatisfy({ Wire.supportsInput262($0) }),
              Wire.wheel(p, dx: 0, dy: 1, mods: 0, pixel: true)[2] == 3,
              Wire.wheel(p, dx: 0, dy: 1, mods: 0, pixel: true, continuous: true)[2] == 7,
              Wire.wheel(p, dx: 0, dy: 1, mods: 0, pixel: true, momentum: true)[2] == 15 else {
            throw ViewerError("Wheel compatibility")
        }
    }

    static func check() throws {
        try input262()
        let endpoint = try Endpoint("desk.example.ts.net")
        let json = #"{"displays":[{"id":"one","primary":true,"width":1440,"height":900,"pixelWidth":2880,"pixelHeight":1800}],"sessions":[]}"#
        let host = try JSONDecoder().decode(RemoteHost.self, from: Data(json.utf8))
        let modern = try JSONDecoder().decode(RemoteHost.self, from: Data(#"{"displays":[],"deviceId":"abcdefghijklmnop","stylus":true}"#.utf8))
        let malformed = try JSONDecoder().decode(RemoteHost.self, from: Data(#"{"displays":[],"deviceId":"bad","stylus":"true"}"#.utf8))
        let solo = ViewerScope(deviceID: modern.deviceId, sessions: ["first"])
        let group = ViewerScope(deviceID: modern.deviceId, sessions: ["first", "second"])
        let legacy = ViewerScope(deviceID: nil, sessions: ["first"], legacy: true)
        func status(_ members: [String], locked: Bool = false, local: Bool = false) throws -> RemoteHost {
            let data = try JSONSerialization.data(withJSONObject: [
                "displays": [], "deviceId": "abcdefghijklmnop", "sessionLocked": locked,
                "sameDevice": local, "sessions": members.map { ["id": $0] }
            ])
            return try JSONDecoder().decode(RemoteHost.self, from: data)
        }
        let first = try status(["first"])
        let pair = try status(["second","first"])
        let invalid = try status(["bad/id"])
        var changed = first
        changed.deviceId = nil
        guard solo.matches(first), !solo.matches(changed), !solo.matches(pair), !group.matches(first),
              group.matches(pair), !solo.matches(modern), !legacy.matches(host),
              !solo.matches(try status(["first"], locked: true)), !solo.matches(try status(["first"], local: true)),
              !group.matches(try status(["first","other"])), !group.matches(try status(["first","first"])),
              invalid.invalidOwnership, invalid.sessions == nil, !legacy.matches(invalid),
              legacy.matches(try JSONDecoder().decode(RemoteHost.self, from: Data(#"{"displays":[]}"#.utf8)))
        else { throw ViewerError("Incorrect active session scope") }
        let pen = PenFrame.encode(phase: .down, x: 0.5, y: 2, pressure: 0.25, tiltX: -1, tiltY: 90,
                                  azimuth: 360, roll: -90, barrel: true, eraser: true, sequence: 0x11223344)
        guard host.deviceId == nil, host.stylus == nil, modern.stylus == true,
              modern.deviceId == "abcdefghijklmnop", malformed.deviceId == nil, malformed.stylus == nil,
              pen == Data([9,61,0,128,255,255,0,64,156,255,40,35,0,0,120,105,68,51,34,17]),
              PenFrame.encode(phase: .up, x: .nan, y: -.infinity, pressure: 1, sequence: 0)
                == Data([9,3] + Array(repeating: 0, count: 18))
        else { throw ViewerError("Optional server capabilities or pen packet changed") }
        let duplicate = #"{"displays":[{"id":"one"},{"id":"one"}]}"#
        let offer = Offer(sdp: "test", displayID: "one", clientId: "viewer")
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(offer)) as? [String: Any]
        guard endpoint.url.absoluteString == "https://desk.example.ts.net:7443",
              !SignalingClient(endpoint: endpoint).isLAN,
              (try? Endpoint("http://desk.example.ts.net:7443")) == nil,
              try host.selectedDisplay() == "one", ScreenMode(host.displays[0])?.hiDPI == true,
              (try? JSONDecoder().decode(RemoteHost.self, from: Data(duplicate.utf8))) == nil,
              body?["codec"] as? String == "H264", body?["audio"] as? Bool == false
        else { throw ViewerError("Host validation or offer contract changed") }
        let box = Geometry.fit(CGSize(width: 4, height: 3), in: CGRect(x: 0, y: 0, width: 800, height: 800))
        var pacing = FramePacing()
        guard Geometry.point(.zero, box) == nil,
              let point = Geometry.point(CGPoint(x: 400, y: 400), box),
              Wire.pointer(point, mods: 0, sequence: 1) == Data([1,0,0,128,0,128,1,0,0,0]),
              Wire.text("é") == Data([7,2,0,195,169]),
              pacing.schedule(source: 0, now: 7, mode: .interactive, jitter: 0) == 7,
              HEVCAccessUnit(Data([0,0,1])) == nil, (try? MediaPath.tailOnly("v=0")) == nil,
              RemoteFile.safe("example.txt"), !RemoteFile.safe("../example.txt")
        else { throw ViewerError("Input, media or transfer contract changed") }
    }
}
