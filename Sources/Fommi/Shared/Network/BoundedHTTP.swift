import CryptoKit
import Foundation

// One request per session. Only its serial delegate queue touches the response state.
final class BoundedHTTP: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let limit: Int
    let invalid: any Error
    let validate: (HTTPURLResponse) throws -> Void
    let redirect: (URL?, URL?) -> Bool
    let file: FileHandle?
    private let result = AsyncThrowingStream<Data, Error>.makeStream()
    private var received = 0
    private var buffer = Data()
    private var digest = SHA256()
    private var accepted = false

    init(limit: Int, invalid: any Error, file: FileHandle? = nil,
         redirect: @escaping @Sendable (URL?, URL?) -> Bool = { _, _ in false },
         validate: @escaping @Sendable (HTTPURLResponse) throws -> Void) {
        self.limit = limit
        self.invalid = invalid
        self.file = file
        self.redirect = redirect
        self.validate = validate
    }

    // Return the body for small responses or the verified-length file's digest.
    func read(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> Data {
        try Task.checkCancellation()
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()
        var iterator = result.stream.makeAsyncIterator()
        let output = try await iterator.next()
        try Task.checkCancellation()
        guard let output else { throw invalid }
        return output
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(redirect(response.url, request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard !accepted, let http = response as? HTTPURLResponse else { throw invalid }
            try validate(http)
            guard http.expectedContentLength <= limit else { throw invalid }
            accepted = true
            completionHandler(.allow)
        } catch {
            result.continuation.finish(throwing: error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            guard accepted, data.count <= limit - received else { throw invalid }
            received += data.count
            if let file {
                try file.write(contentsOf: data)
                digest.update(data: data)
            } else {
                buffer.append(data)
            }
        } catch {
            accepted = false
            result.continuation.finish(throwing: error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do {
            if let error { throw error }
            guard accepted else { throw invalid }
            if let file {
                try file.close()
                guard received == limit else { throw invalid }
                result.continuation.yield(Data(digest.finalize()))
            } else {
                result.continuation.yield(buffer)
            }
            result.continuation.finish()
        } catch {
            try? file?.close()
            result.continuation.finish(throwing: error)
        }
    }
}
