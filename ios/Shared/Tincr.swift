import CTincr
import Foundation
import TincrKit

extension NetworkStore {
    /// Shared by app and tunnel. Nil: the app was signed without its App Group.
    static let shared: NetworkStore? = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String
        return group.flatMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))
            .map(NetworkStore.init(container:))
    }()
}

/// What tincr could not do, in English for whoever helps. iOS passes only the
/// code and `errorUserInfo` from the tunnel to the app.
struct TincrError: CustomNSError {
    static let errorDomain = "tincr"
    var code: Int32 = 1
    let message: String

    var errorCode: Int { Int(code) }
    var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: message] }
}

/// `tinc join`, which takes up to a minute. `code` of the error is 2 if the
/// inviter was not reached and 3 if it refused.
func tincJoin(_ url: String, in directory: URL) throws {
    var message: UnsafeMutablePointer<CChar>?
    let code = tincr_join(directory.path, url, &message)
    if code != 0 { throw TincrError(code: code, message: take(message) ?? "") }
}

/// tincd on a thread of this process.
final class Daemon {
    private final class Callback {
        let exited: () -> Void
        init(_ exited: @escaping () -> Void) { self.exited = exited }
    }

    private let handle: OpaquePointer

    /// Closes `tunnel` in the end. `exited` runs on a thread of tincd, after
    /// `stop()` too.
    init(directory: URL, tunnel: Int32, options: String, exited: @escaping () -> Void) throws {
        let callback = Unmanaged.passRetained(Callback(exited))
        var message: UnsafeMutablePointer<CChar>?
        let handle = tincr_start(
            directory.path, tunnel, options,
            { Unmanaged<Callback>.fromOpaque($0!).takeRetainedValue().exited() }, callback.toOpaque(), &message)
        guard let handle else {
            callback.release()
            throw TincrError(message: take(message) ?? "")
        }
        self.handle = handle
    }

    /// Nil if tincd does not answer.
    func request(_ request: String) -> String? {
        take(tincr_request(handle, request))
    }

    /// The last call.
    func stop() {
        tincr_stop(handle)
    }

    /// Sends the log of this process to `sink`, on any thread.
    static func log(to sink: @escaping (String) -> Void) {
        final class Sink {
            let write: (String) -> Void
            init(_ write: @escaping (String) -> Void) { self.write = write }
        }
        // There is one until the process ends.
        let context = Unmanaged.passRetained(Sink(sink)).toOpaque()
        tincr_set_log({ Unmanaged<Sink>.fromOpaque($0!).takeUnretainedValue().write(String(cString: $1!)) }, context)
    }
}

private func take(_ string: UnsafeMutablePointer<CChar>?) -> String? {
    defer { tincr_free(string) }
    return string.map { String(cString: $0) }
}
