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
    static func check() throws {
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
