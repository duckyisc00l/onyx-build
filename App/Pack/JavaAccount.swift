import Foundation
import CryptoKit

/// Microsoft sign-in (device code flow) → Xbox Live → Minecraft services, to check the player
/// owns Java Edition, then download that version's client jar from Mojang.
/// Scheme: https://minecraft.wiki/w/Microsoft_authentication
enum JavaAccount {
    /// The Azure app ID from project.yml. Must be approved for the Minecraft API
    /// (https://aka.ms/mce-reviewappid), or login_with_xbox answers 403.
    static var clientID: String {
        (Bundle.main.object(forInfoDictionaryKey: "OnyxMSClientID") as? String ?? "").trimmingCharacters(in: .whitespaces)
    }

    struct DeviceCode {
        let deviceCode: String
        let userCode: String
        let verificationURI: URL
        let interval: Int
        let expiresIn: Int
    }

    enum Failure: LocalizedError {
        case noClientID, appNotApproved, noXboxAccount, childAccount, doesNotOwnJava, timedOut
        case server(String)
        var errorDescription: String? {
            switch self {
            case .noClientID: return "Microsoft sign-in isn't set up in this build yet (no Azure app ID). You can still pick your .jar."
            case .appNotApproved: return "Microsoft accepted the sign-in, but Onyx's Azure app isn't approved for Minecraft yet."
            case .noXboxAccount: return "This Microsoft account has no Xbox profile. Sign in once at minecraft.net, then try again."
            case .childAccount: return "This is a child account. An adult needs to add it to a Microsoft family first."
            case .doesNotOwnJava: return "This Microsoft account doesn't own Minecraft: Java Edition."
            case .timedOut: return "The sign-in code ran out. Try again."
            case .server(let s): return s
            }
        }
    }

    // MARK: HTTP

    private static func request(_ url: String, form: [String: String]? = nil, json: [String: Any]? = nil,
                                bearer: String? = nil) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: URL(string: url)!)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let b = bearer { r.setValue("Bearer \(b)", forHTTPHeaderField: "Authorization") }
        if let f = form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var c = URLComponents(); c.queryItems = f.map { URLQueryItem(name: $0.key, value: $0.value) }
            r.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        } else if let j = json {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: j)
        }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (status, obj)
    }

    // MARK: Sign-in

    static func startSignIn() async throws -> DeviceCode {
        guard !clientID.isEmpty else { throw Failure.noClientID }
        let (status, j) = try await request("https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode",
                                            form: ["client_id": clientID, "scope": "XboxLive.signin offline_access"])
        guard status == 200, let dc = j["device_code"] as? String, let uc = j["user_code"] as? String,
              let uri = (j["verification_uri"] as? String).flatMap(URL.init(string:)) else {
            throw Failure.server("Microsoft sign-in failed (\(status)): \(j["error_description"] ?? j["error"] ?? "no details")")
        }
        return DeviceCode(deviceCode: dc, userCode: uc, verificationURI: uri,
                          interval: j["interval"] as? Int ?? 5, expiresIn: j["expires_in"] as? Int ?? 900)
    }

    /// Polls until the player has entered the code, then returns a Minecraft access token and name.
    static func finishSignIn(_ dc: DeviceCode) async throws -> (token: String, name: String?) {
        var wait = UInt64(dc.interval)
        let deadline = Date().addingTimeInterval(TimeInterval(dc.expiresIn))
        var msToken: String?
        while msToken == nil {
            guard Date() < deadline else { throw Failure.timedOut }
            try await Task.sleep(nanoseconds: wait * 1_000_000_000)
            let (status, j) = try await request("https://login.microsoftonline.com/consumers/oauth2/v2.0/token", form: [
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "client_id": clientID, "device_code": dc.deviceCode])
            if status == 200 { msToken = j["access_token"] as? String; break }
            switch j["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": wait += 5
            case "expired_token": throw Failure.timedOut
            default: throw Failure.server("Microsoft sign-in failed: \(j["error_description"] ?? j["error"] ?? status)")
            }
        }
        Log.write("Microsoft sign-in ok")

        let (s1, xbl) = try await request("https://user.auth.xboxlive.com/user/authenticate", json: [
            "Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com", "RpsTicket": "d=\(msToken!)"],
            "RelyingParty": "http://auth.xboxlive.com", "TokenType": "JWT"])
        guard s1 == 200, let xblToken = xbl["Token"] as? String else { throw Failure.server("Xbox Live sign-in failed (\(s1)).") }

        let (s2, xsts) = try await request("https://xsts.auth.xboxlive.com/xsts/authorize", json: [
            "Properties": ["SandboxId": "RETAIL", "UserTokens": [xblToken]],
            "RelyingParty": "rp://api.minecraftservices.com/", "TokenType": "JWT"])
        if s2 == 401 {
            switch xsts["XErr"] as? Int {
            case 2148916233: throw Failure.noXboxAccount
            case 2148916238: throw Failure.childAccount
            default: throw Failure.server("Xbox Live refused the sign-in (XErr \(xsts["XErr"] ?? "?")).")
            }
        }
        guard s2 == 200, let xstsToken = xsts["Token"] as? String,
              let claims = xsts["DisplayClaims"] as? [String: Any], let xui = claims["xui"] as? [[String: Any]],
              let uhs = xui.first?["uhs"] as? String else { throw Failure.server("Xbox Live sign-in failed (\(s2)).") }

        let (s3, mc) = try await request("https://api.minecraftservices.com/authentication/login_with_xbox",
                                         json: ["identityToken": "XBL3.0 x=\(uhs);\(xstsToken)"])
        if s3 == 403 { throw Failure.appNotApproved }
        guard s3 == 200, let token = mc["access_token"] as? String else { throw Failure.server("Minecraft sign-in failed (\(s3)).") }

        let (s4, profile) = try await request("https://api.minecraftservices.com/minecraft/profile", bearer: token)
        return (token, s4 == 200 ? profile["name"] as? String : nil)
    }

    /// Java Edition owners (bought, or through Game Pass) have a game entitlement or a Java profile.
    static func ownsJava(token: String, hasProfile: Bool) async throws -> Bool {
        if hasProfile { return true }
        let (status, j) = try await request("https://api.minecraftservices.com/entitlements/mcstore", bearer: token)
        guard status == 200 else { throw Failure.server("Couldn't check what this account owns (\(status)).") }
        let names = (j["items"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return names.contains("game_minecraft") || names.contains("product_minecraft")
    }

    // MARK: Download

    /// Downloads the newest release's client jar from Mojang and checks its SHA-1.
    static func downloadLatestClient(progress: @escaping (String) -> Void) async throws -> URL {
        let (_, manifest) = try await request("https://piston-meta.mojang.com/mc/game/version_manifest_v2.json")
        guard let latest = (manifest["latest"] as? [String: Any])?["release"] as? String,
              let versions = manifest["versions"] as? [[String: Any]],
              let meta = versions.first(where: { $0["id"] as? String == latest })?["url"] as? String
        else { throw Failure.server("Couldn't read Mojang's version list.") }
        let (_, version) = try await request(meta)
        guard let client = (version["downloads"] as? [String: Any])?["client"] as? [String: Any],
              let url = (client["url"] as? String).flatMap(URL.init(string:)), let sha1 = client["sha1"] as? String
        else { throw Failure.server("Couldn't find the \(latest) download.") }
        let mb = (client["size"] as? Int ?? 0) / 1_000_000
        progress("Downloading Minecraft \(latest) (\(mb) MB)…")
        Log.write("Downloading \(latest) client from \(url)")

        let (tmp, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.server("The download failed.") }
        let dest = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("client.jar")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        let digest = Insecure.SHA1.hash(data: try Data(contentsOf: dest, options: .alwaysMapped))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex == sha1 else { try? FileManager.default.removeItem(at: dest); throw Failure.server("The download was damaged. Try again.") }
        Log.write("Client jar \(latest) downloaded, SHA-1 ok")
        return dest
    }
}
