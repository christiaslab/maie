import AppKit
import CryptoKit
import Foundation
import Network
import Security

public enum OpenAIWire {
    public static let resource = "https://api.openai.com/v1"
    public static let issuer = "https://auth.openai.com"
    public static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    public static func responseBody(model: ModelChoice, effort: ReasoningEffort, input: [[String: Any]],
                                    instructions: String, structuredDraft: Bool) throws -> [String: Any] {
        guard model.efforts.contains(effort) else { throw MaieError.message("Choose an effort supported by this model.") }
        var body: [String: Any] = ["model": model.id, "input": input, "instructions": instructions,
                                   "store": false, "stream": true]
        if effort != .modelDefault { body["reasoning"] = ["effort": effort.rawValue] }
        if structuredDraft { body["text"] = DraftResponse.outputFormat }
        return body
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func decode64(_ text: String) throws -> Data {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: value) else { throw MaieError.message("Invalid sign-in token.") }
        return data
    }

    public static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw MaieError.message("Could not prepare secure sign-in.")
        }
        return base64URL(Data(bytes))
    }

    public static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return Data(values.sorted { $0.key < $1.key }.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&").utf8)
    }

    public static func request(_ path: String, form values: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: issuer + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(values)
        request.timeoutInterval = 30
        return request
    }

    public static func httpErrorMessage(statusCode: Int, route: BillingRoute, modelID: String? = nil) -> String {
        // Never expose a raw response, URL, token, or personal prompt in an error.
        let provider = route.providerName
        switch statusCode {
        case 401:
            if route == .chatGPTPlan { return "OpenAI sign-in expired. Continue with ChatGPT again." }
            return "\(provider) rejected the credentials (HTTP 401). Check your key or endpoint settings. No billing fallback was used."
        case 402:
            return "\(provider) credits are required for this model (HTTP 402). Pick a free model or add credits. No billing fallback was used."
        case 403:
            return "This account or model is not eligible on \(provider). Check permissions and usage. No billing fallback was used."
        case 429:
            if route == .openRouter && (modelID?.hasSuffix(":free") == true || modelID == "openrouter/free") {
                return "This free OpenRouter model is temporarily rate-limited (HTTP 429). Try another free model, Free Models Router, or retry shortly. Your draft is saved."
            }
            return "\(provider) usage limit reached. Manage usage or retry later. Your draft is saved."
        default:
            return "\(provider) request failed (HTTP \(statusCode)). No billing fallback was used."
        }
    }

    public static func checked(_ request: URLRequest, route: BillingRoute = .chatGPTPlan) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MaieError.message("Provider returned an invalid response.") }
        guard (200...299).contains(http.statusCode) else {
            throw MaieError.message(httpErrorMessage(statusCode: http.statusCode, route: route))
        }
        return data
    }

    public static func json(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MaieError.message("Provider returned an unexpected response.")
        }
        return value
    }

    public static func der(_ tag: UInt8, _ bytes: Data) -> Data {
        var length = bytes.count
        var prefix = Data([tag])
        if length < 128 { prefix.append(UInt8(length)) }
        else {
            var digits: [UInt8] = []
            while length > 0 { digits.insert(UInt8(length & 255), at: 0); length >>= 8 }
            prefix.append(0x80 | UInt8(digits.count)); prefix.append(contentsOf: digits)
        }
        return prefix + bytes
    }

    public static func rsaKey(modulus: Data, exponent: Data) throws -> SecKey {
        func integer(_ data: Data) -> Data {
            let bytes = Data(data.drop(while: { $0 == 0 }))
            return der(0x02, (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes)
        }
        let key = der(0x30, integer(modulus) + integer(exponent))
        var error: Unmanaged<CFError>?
        guard let result = SecKeyCreateWithData(key as CFData,
            [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
             kSecAttrKeyClass as String: kSecAttrKeyClassPublic] as CFDictionary, &error) else {
            throw MaieError.message("Could not verify OpenAI identity.")
        }
        return result
    }

    public static func validateIDToken(_ token: String, clientID: String, nonce: String) async throws -> [String: Any] {
        let parts = token.split(separator: ".").map(String.init)
        guard parts.count == 3 else { throw MaieError.message("Invalid identity token.") }
        let header = try json(decode64(parts[0]))
        guard header["alg"] as? String == "RS256", let kid = header["kid"] as? String else {
            throw MaieError.message("Unsupported identity signature.")
        }
        let jwks = try json(await checked(URLRequest(url: URL(string: issuer + "/.well-known/jwks.json")!)))
        guard let keys = jwks["keys"] as? [[String: Any]],
              let key = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = key["n"] as? String, let e = key["e"] as? String else {
            throw MaieError.message("OpenAI identity key was not found.")
        }
        let publicKey = try rsaKey(modulus: decode64(n), exponent: decode64(e))
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
            signed as CFData, try decode64(parts[2]) as CFData, nil) else {
            throw MaieError.message("OpenAI identity signature was rejected.")
        }
        let claims = try json(decode64(parts[1]))
        try validateClaims(claims, clientID: clientID, nonce: nonce)
        return claims
    }

    public static func validateClaims(_ claims: [String: Any], clientID: String, nonce: String, now: Date = Date()) throws {
        let audience = (claims["aud"] as? [String]) ?? [claims["aud"] as? String ?? ""]
        guard claims["iss"] as? String == issuer, audience.contains(clientID),
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970,
              claims["nonce"] as? String == nonce,
              let subject = claims["sub"] as? String, !subject.isEmpty,
              audience.count <= 1 || claims["azp"] as? String == clientID else {
            throw MaieError.message("OpenAI identity did not match this sign-in attempt.")
        }
        if let notBefore = claims["nbf"] as? Double, notBefore > now.timeIntervalSince1970 + 30 {
            throw MaieError.message("OpenAI identity is not valid yet.")
        }
    }
}

// A temporary loopback-only listener. No credentials appear in browser success text.
@MainActor public final class OAuthCallback {
    private var listener: NWListener?
    private var readiness: CheckedContinuation<Void, Error>?
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var outcome: Result<[String: String], Error>?
    private var timeout: Task<Void, Never>?
    private var accepted = false
    public var redirectURI = ""
    public var expectedState = ""

    public init() {}

    public func start() async throws {
        try Task.checkCancellation()
        if let outcome { _ = try outcome.get(); return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.receive(connection) }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                readiness = ready
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor in
                        guard let self, self.outcome == nil else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port else {
                                self.finish(.failure(MaieError.message("Could not start local sign-in callback."))); return
                            }
                            self.redirectURI = "http://127.0.0.1:\(port.rawValue)/auth/callback"
                            self.readiness?.resume(); self.readiness = nil
                        case .failed:
                            self.finish(.failure(MaieError.message("Could not start local sign-in callback.")))
                        case .cancelled: self.cancel()
                        default: break
                        }
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try Task.checkCancellation()
    }

    public func wait(openBrowser: () throws -> Void = {}) async throws -> [String: String] {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let outcome { continuation.resume(with: outcome); return }
                self.continuation = continuation
                timeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 180_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.finish(.failure(MaieError.message("Sign-in timed out. Try Continue with ChatGPT again.")))
                }
                // Install the continuation before opening even a fast existing browser login.
                do { try openBrowser() } catch { finish(.failure(error)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    public func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<[String: String], Error>) {
        guard outcome == nil else { return }
        outcome = result
        switch result {
        case .success: readiness?.resume()
        case .failure(let error): readiness?.resume(throwing: error)
        }
        readiness = nil
        continuation?.resume(with: result); continuation = nil
        timeout?.cancel(); timeout = nil
        listener?.cancel(); listener = nil
    }

    private func receive(_ connection: NWConnection, buffer: Data = Data()) {
        if buffer.isEmpty { connection.start(queue: .main) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] bytes, _, complete, error in
            Task { @MainActor in
                guard let self, self.outcome == nil else { connection.cancel(); return }
                let data = buffer + (bytes ?? Data())
                guard data.count <= 16_384, error == nil else { connection.cancel(); return }
                guard let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") else {
                    if complete { connection.cancel() } else { self.receive(connection, buffer: data) }; return
                }
                let first = text.components(separatedBy: "\r\n")[0].split(separator: " ")
                var values: [String: String] = [:]
                var valid = first.count == 3 && first[0] == "GET" && !self.accepted
                if valid, let parts = URLComponents(string: "http://127.0.0.1" + first[1]), parts.path == "/auth/callback" {
                    for item in parts.queryItems ?? [] {
                        if values[item.name] != nil { valid = false }
                        values[item.name] = item.value ?? ""
                    }
                    valid = valid && values["state"] == self.expectedState
                } else { valid = false }
                let body = valid ? "Maie received your sign-in. Return to Maie to see the result." : "Invalid callback. Return to Maie and try again."
                let response = "HTTP/1.1 \(valid ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if valid { self.accepted = true; self.finish(.success(values)) }
            }
        }
    }
}
