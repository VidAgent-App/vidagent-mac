// One file of the voice's model, downloaded from Hugging Face (FreeVoice.source). The bytes go into "<file>.part"
// next to where the file belongs, and the file moves into place only when it's whole, so a download that stopped (a
// stall, a dropped connection, the × on the progress card, the app closed) carries on from the bytes already there the
// next time, with a Range request. A host that sends the whole file anyway starts it over. It may use cellular: the
// download question says so first (FreeVoice.downloadQuestion).
import Foundation

enum FreeVoiceDownload {
  /// Where the bytes collect until the file is whole.
  static func part(_ dest: URL) -> URL { dest.appendingPathExtension("part") }

  /// Downloads `url` to `dest`, which should be `bytes` long, carrying on from a part left earlier. `progress` gets how
  /// many of the file's bytes are in. Gives up after `tries` attempts in a row that fail; throws CancellationError when
  /// the task is cancelled (the part stays, to carry on from).
  static func fetch(_ url: URL, to dest: URL, bytes expected: Int, tries: Int = 4,
                    configuration: URLSessionConfiguration = .default,
                    progress: @escaping @Sendable (Int) -> Void) async throws {
    let part = part(dest)
    for attempt in 1...tries {
      try Task.checkCancellation()
      var have = size(part)
      if have > expected { try? FileManager.default.removeItem(at: part); have = 0 }
      if have == expected { break }
      if have == 0 { FileManager.default.createFile(atPath: part.path, contents: nil) }
      var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)   // no data for 30 s: a stall
      req.allowsCellularAccess = true
      if have > 0 { req.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
      progress(have)
      do {
        try await once(req, into: part, from: have, expected: expected, configuration: configuration, progress: progress)
        if size(part) == expected { break }
        // closed early with no error: carry on from what's in
      } catch let error as URLError where error.code == .cancelled {
        throw CancellationError()
      } catch is CancellationError {
        throw CancellationError()
      } catch Answer.startOver {
        try? FileManager.default.removeItem(at: part)
      } catch Answer.refused(let status) {
        throw AudioMaker.Failure(errorDescription: "The voice's download was refused (\(status)). Try again later.")
      } catch Answer.wrongSize {                              // not the file the app expects: no point fetching it again
        try? FileManager.default.removeItem(at: part)
        throw AudioMaker.Failure(errorDescription: "The voice didn't download properly. Try again later.")
      } catch {
        if attempt == tries { throw error }
      }
      if attempt == tries { throw AudioMaker.Failure(errorDescription: "The voice's download stopped. Try again.") }
      try await Task.sleep(for: .seconds(Double(attempt) * retryPause))
    }
    try? FileManager.default.removeItem(at: dest)
    try FileManager.default.moveItem(at: part, to: dest)
  }

  /// Seconds before another try, times the try's number (tests make it shorter).
  nonisolated(unsafe) static var retryPause = 1.0

  static func size(_ url: URL) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
  }

  /// What the server's answer means for the part.
  enum Answer: Error { case startOver, refused(Int), wrongSize }

  /// One request: its bytes appended to the part (or written over it, when the server sent the whole file).
  private static func once(_ req: URLRequest, into part: URL, from have: Int, expected: Int, configuration: URLSessionConfiguration,
                           progress: @escaping @Sendable (Int) -> Void) async throws {
    let handle = try FileHandle(forWritingTo: part)
    defer { try? handle.close() }
    let delegate = Delegate(handle: handle, have: have, expected: expected, progress: progress)
    let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let task = session.dataTask(with: req)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
        delegate.wait { c.resume(with: $0) }              // (a task cancelled before this still ends here: wait keeps its result)
        task.resume()
      }
    } onCancel: { task.cancel() }
  }

  private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let handle: FileHandle
    let progress: @Sendable (Int) -> Void
    let expected: Int
    private var at: Int, told = 0
    private var answer: Answer?, failed: Error?
    init(handle: FileHandle, have: Int, expected: Int, progress: @escaping @Sendable (Int) -> Void) {
      self.handle = handle; self.at = have; self.expected = expected; self.progress = progress
    }

    // The ending, handed to whoever waits for it, whichever comes first: the task's end or the wait.
    private let lock = NSLock()
    private var done: ((Swift.Result<Void, Error>) -> Void)?, ended: Swift.Result<Void, Error>?
    func wait(_ then: @escaping (Swift.Result<Void, Error>) -> Void) {
      lock.lock()
      if let ended { lock.unlock(); then(ended); return }
      done = then; lock.unlock()
    }
    private func end(_ result: Swift.Result<Void, Error>) {
      lock.lock()
      let then = done; done = nil
      if then == nil { ended = result }
      lock.unlock()
      then?(result)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
      let status = (response as? HTTPURLResponse)?.statusCode ?? 200
      let range = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") ?? ""
      // the whole file's size, from "bytes a-b/total" or a whole file's length: a different file is refused
      let total = status == 206 ? range.split(separator: "/").last.flatMap { Int($0) } : (status == 200 && response.expectedContentLength >= 0 ? Int(response.expectedContentLength) : nil)
      if let total, total != expected, status == 200 || status == 206 { answer = .wrongSize; completionHandler(.cancel); return }
      switch status {
      case 206 where range.hasPrefix("bytes \(at)-"):
        break                                                 // the rest, from where the part ends
      case 200, 206:                                          // the whole file (or a range that isn't ours): from the start
        at = 0
        do { try handle.truncate(atOffset: 0) } catch { failed = error; completionHandler(.cancel); return }
      case 416:                                               // the part is longer than the file now: start over
        answer = .startOver; completionHandler(.cancel); return
      default:
        answer = .refused(status); completionHandler(.cancel); return
      }
      do { try handle.seekToEnd() } catch { failed = error; completionHandler(.cancel); return }
      completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
      guard failed == nil else { return }
      do { try handle.write(contentsOf: data) } catch { failed = error; dataTask.cancel(); return }
      at += data.count
      if at - told >= 1 << 20 { told = at; progress(at) }     // every 1 MB is plenty for a progress bar
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
      try? handle.synchronize()
      if let answer { end(.failure(answer)); return }
      if let failed { end(.failure(failed)); return }
      if let error { end(.failure(error)); return }
      progress(at)
      end(.success(()))
    }
  }
}
