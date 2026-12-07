import CryptoKit
import Foundation

/// Lets a download use your YouTube sign-in (for age-restricted songs): while it's on, the player requests
/// YouTubeKit makes carry your YouTube cookies and signed-in header, so YouTube answers as it would to you.
/// YouTubeKit then decodes the file links as usual. Only player requests to youtube.com are touched.
final class SignedInYouTube: URLProtocol {
    private static let lock = NSLock()
    private static var cookie: String?
    private static var sapisid: String?
    private static var users = 0
    private static var installed = false
    private static let origin = "https://www.youtube.com"
    private static let session = URLSession(configuration: .ephemeral)
    private static let marker = "drift.signedIn"

    private var forwarded: URLSessionDataTask?

    /// Signed-in requests on (counted, so overlapping downloads don't turn it off for each other).
    static func begin(cookie: String, sapisid: String) {
        lock.lock()
        defer { lock.unlock() }
        if !installed {
            URLProtocol.registerClass(SignedInYouTube.self)
            installed = true
        }
        self.cookie = cookie
        self.sapisid = sapisid
        users += 1
    }

    static func end() {
        lock.lock()
        defer { lock.unlock() }
        users = max(0, users - 1)
        if users == 0 { cookie = nil; sapisid = nil }
    }

    private static var credentials: (cookie: String, sapisid: String)? {
        lock.lock()
        defer { lock.unlock() }
        guard let cookie, let sapisid else { return nil }
        return (cookie, sapisid)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard credentials != nil, let url = request.url, url.host == "www.youtube.com",
              url.path.hasPrefix("/youtubei/v1/player"),
              URLProtocol.property(forKey: marker, in: request) == nil else { return false }
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let creds = Self.credentials,
              let copy = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        URLProtocol.setProperty(true, forKey: Self.marker, in: copy)
        // The body arrives as a stream inside a URLProtocol: read it back.
        if copy.httpBody == nil, let stream = request.httpBodyStream {
            copy.httpBodyStream = nil
            copy.httpBody = Self.read(stream)
        }
        let ts = Int(Date().timeIntervalSince1970)
        let digest = Insecure.SHA1.hash(data: Data("\(ts) \(creds.sapisid) \(Self.origin)".utf8))
        copy.httpShouldHandleCookies = false
        copy.setValue(creds.cookie, forHTTPHeaderField: "Cookie")
        copy.setValue("SAPISIDHASH \(ts)_" + digest.map { String(format: "%02x", $0) }.joined(), forHTTPHeaderField: "Authorization")
        copy.setValue(Self.origin, forHTTPHeaderField: "X-Origin")
        copy.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        forwarded = Self.session.dataTask(with: copy as URLRequest) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            if let response { self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
            if let data { self.client?.urlProtocol(self, didLoad: data) }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        forwarded?.resume()
    }

    override func stopLoading() {
        forwarded?.cancel()
    }

    private static func read(_ stream: InputStream) -> Data {
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}
