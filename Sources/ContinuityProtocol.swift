import Foundation

struct ContinuityRequest: Codable, Sendable {
    let op: String
    var name: String? = nil
    var session: String? = nil
    var epoch: Int? = nil
    var host: String? = nil
    var deviceId: String? = nil
    var members: [String]? = nil
    var clientId: String? = nil
}

struct ContinuityReply: Codable, Sendable {
    let state: String
    let epoch: Int
    let controller: String
    let members: [String]
    var host: String? = nil
    var deviceId: String? = nil
    var clientId: String? = nil
    var displayID: String? = nil
    var names: [String:String]? = nil
    var joining: Bool? = nil
    var panes: [String:[String]]? = nil
    var expanding: String? = nil
}
