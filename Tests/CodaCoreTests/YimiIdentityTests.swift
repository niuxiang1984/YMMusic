import Foundation
import Testing
@testable import CodaCore

@Suite("Yimi Music product isolation")
struct YimiIdentityTests {
    @Test func releasesAndDevelopmentHaveSeparateNamespaces() {
        #expect(YimiIdentity.namespace(for: "com.yimi.music") == "com.yimi.music")
        #expect(YimiIdentity.namespace(for: "com.yimi.music.dev") == "com.yimi.music.dev")
        #expect(YimiIdentity.namespace(for: "sb.moe.kumone.dev") == "com.yimi.music")
        #expect(YimiIdentity.namespace(for: nil) == "com.yimi.music")
        #expect(YimiPaths.applicationSupport.lastPathComponent == YimiIdentity.namespace)
        #expect(YimiPaths.imageCache.path.contains(YimiIdentity.namespace + "/images"))
    }

    @Test func unreleasedRepositoryHasAnUnderstandableResponse() throws {
        let url = try #require(URL(string: "https://api.github.com/repos/niuxiang1984/YMMusic/releases/latest"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
        #expect(throws: ReleaseChecker.UpdateError.self) {
            try ReleaseChecker.parseLatest(data: Data(), response: response)
        }
    }

    @Test func newReleaseUsesYimiMusicAsset() throws {
        let url = try #require(URL(string: "https://api.github.com/repos/niuxiang1984/YMMusic/releases/latest"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let payload = Data(#"{"tag_name":"v0.1.1","html_url":"https://github.com/niuxiang1984/YMMusic/releases/tag/v0.1.1","assets":[{"name":"YimiMusic-iOS-0.1.1.ipa","browser_download_url":"https://github.com/niuxiang1984/YMMusic/releases/download/v0.1.1/YimiMusic-iOS-0.1.1.ipa"}]}"#.utf8)
        let release = try ReleaseChecker.parseLatest(data: payload, response: response)
        #expect(release.version == "0.1.1")
        #expect(release.ipaURL?.lastPathComponent == "YimiMusic-iOS-0.1.1.ipa")
    }
    @MainActor @Test func loginTransferRejectsOtherProductBeforeCredentialAccess() throws {
        let account = MusicAccount(id: "netease:42", provider: .netease, userID: "42",
                                   nickname: "Fixture", credentials: ["MUSIC_U": "synthetic"])
        let encoder = JSONEncoder()
        let old = MusicAccountManager.LoginTransfer(format: "kumone-login", version: 1, accounts: [account])
        let text = String(decoding: try encoder.encode(old), as: UTF8.self)
        #expect(throws: (any Error).self) { try MusicAccountManager.decodeLoginTransfer(text) }
        let current = MusicAccountManager.LoginTransfer(format: "yimi-music-login", version: 1, accounts: [account])
        let accepted = try MusicAccountManager.decodeLoginTransfer(String(decoding: try encoder.encode(current), as: UTF8.self))
        #expect(accepted.accounts.first?.id == "netease:42")
    }
    @Test func requestEncryptionRetainsUpstreamProtocolConstants() {
        let result = NeteaseCrypto.weapi(payload: Data("{}".utf8))
        #expect(result["params"] == "5mw8zRQyOCBTOQT0PwAPQxLmYc/qef/kC0BeaiRwIKA=")
        #expect(result["encSecKey"]?.count == 256)
    }
}
