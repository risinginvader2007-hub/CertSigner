import Foundation

/// Fetches a source's list. Sources are other people's servers, so the size of the answer, the
/// number of redirects and where they lead are checked while it arrives. Nothing is kept: no
/// cookies, no cache, no credentials.
final class SourceFetcher: Sendable {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = SourceLimits.timeout
        configuration.timeoutIntervalForResource = SourceLimits.total
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    /// The answer, with `url` being where redirects ended. Cancelling the caller cancels the request.
    func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let load = SourceLoad()
        let task = session.dataTask(with: request)
        task.delegate = load
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                load.begin(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// One request. Its delegate calls arrive one after the other on the session's queue.
private final class SourceLoad: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Outcome = Result<(Data, HTTPURLResponse), Error>

    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    /// Set when it ended before anyone waited, e.g. cancelled before it started.
    private var outcome: Outcome?
    private var data = Data()
    private var hops = 0
    private var refusal: RepositoryError?

    func begin(_ waiting: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        let ended = lock.withLock { () -> Outcome? in
            if outcome == nil { continuation = waiting }
            return outcome
        }
        if let ended { waiting.resume(with: ended) }
    }

    private func end(_ result: Outcome) {
        let waiting = lock.withLock { () -> CheckedContinuation<(Data, HTTPURLResponse), Error>? in
            guard outcome == nil else { return nil }
            outcome = result
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }

    private func refuse(_ reason: RepositoryError, _ task: URLSessionTask) {
        if refusal == nil { refusal = reason }
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        hops += 1
        if request.url?.scheme?.lowercased() != "https" {
            completionHandler(nil)
            refuse(.insecureRedirect, task)
        } else if hops > SourceLimits.redirects {
            completionHandler(nil)
            refuse(.tooManyRedirects, task)
        } else {
            completionHandler(request)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard refusal == nil, response.expectedContentLength <= Int64(SourceLimits.bytes) else {
            completionHandler(.cancel)
            return refuse(.tooLarge, dataTask)
        }
        completionHandler(.allow)
    }

    /// The announced size can be missing or wrong: what arrives is what counts.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard refusal == nil else { return }
        guard data.count + chunk.count <= SourceLimits.bytes else {
            data = Data()
            return refuse(.tooLarge, dataTask)
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let refusal {
            end(.failure(refusal))
        } else if let error {
            end(.failure(error))
        } else if let http = task.response as? HTTPURLResponse {
            end(.success((data, http)))
        } else {
            end(.failure(URLError(.badServerResponse)))
        }
    }
}
