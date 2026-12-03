import Foundation
import IDevice
import UniformTypeIdentifiers

/// Where the device pairing record lives.
///
/// The mount opens a RemotePairing tunnel to this device, so the file has to be
/// a RemotePairing (RP) record: a plist with an Ed25519 `public_key` /
/// `private_key` pair and a host `identifier` (plus an optional `alt_irk`).
/// That is what StikDebug stores (`pairingFile.plist`, formerly
/// `rp_pairing_file.plist`) and what idevice_pair writes for "Remote pairing".
/// An older lockdown record (`HostID`, `HostCertificate`, … as written by
/// `idevicepair pair` or kept by SideStore) cannot open that tunnel.
enum PairingFileStore {

    /// File providers may report different types for the same pairing record.
    /// Keep the known types and validate the actual bytes after selection.
    static let supportedContentTypes: [UTType] = {
        var types: [UTType] = []

        // The standard property-list type (both XML and binary forms).
        types.append(.propertyList)
        // Some providers report an XML document instead of a property list.
        types.append(.xml)

        // Apple's tooling and the community write these extensions. Build the
        // types from their tags rather than by filename lookup, so they exist
        // even where the system has no UTI registered for the extension.
        for ext in ["mobiledevicepairing", "mobiledevicepair"] {
            if let t = UTType(tag: ext, tagClass: .filenameExtension,
                              conformingTo: .propertyList) {
                types.append(t)
            }
        }
        // A plain `.plist` extension, in case the file keeps it.
        if let t = UTType(tag: "plist", tagClass: .filenameExtension,
                          conformingTo: .propertyList) {
            types.append(t)
        }

        // Accept generic data as well, for files with an unexpected extension.
        types.append(.data)

        return types
    }()

    /// Application Support/Pairing/pairingFile.plist — outside Documents so it
    /// isn't casually deleted from the Files app, since losing it means
    /// re-pairing from a Mac.
    static var storedURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("Pairing/pairingFile.plist")
    }

    static var exists: Bool {
        FileManager.default.fileExists(atPath: storedURL.path)
    }

    /// When the current file was imported — shown in the UI so a stale pairing
    /// file (a common cause of confusing mount failures) is at least visible.
    static var importedAt: Date? {
        try? FileManager.default.attributesOfItem(atPath: storedURL.path)[.modificationDate] as? Date
    }

    /// A locked incoming call opens the record again on the AX worker. Keep it
    /// available after the first unlock following a reboot, including records
    /// imported by versions that used complete protection.
    static func prepareForBackgroundAccess() throws {
        let files = FileManager.default
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
            .posixPermissions: 0o600,
        ]
        let current = try files.attributesOfItem(atPath: storedURL.path)
        guard current[.protectionKey] as? FileProtectionType != .completeUntilFirstUserAuthentication
                || (current[.posixPermissions] as? NSNumber)?.intValue != 0o600 else { return }
        try files.setAttributes(attributes, ofItemAtPath: storedURL.path)
        airRecordLog("Pairing file background access prepared")
    }

    /// Copy a user-picked file into place.
    ///
    /// The picker hands back a security-scoped URL that is only readable inside
    /// a start/stop pair, so the bytes are copied out immediately rather than
    /// holding the URL.
    static func importFile(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        try validate(data)

        let dest = storedURL
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        // 0600 from the start: this file authenticates as a trusted host to the
        // device, so it deserves the same care as a private key.
        try data.write(to: dest, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: dest.path)
        airRecordLog("Pairing file imported (\(data.count)B)")
    }

    /// Posted after a pairing file is stored, so a screen showing the old
    /// state can refresh.
    static let didImport = Notification.Name("PairingFileStore.didImport")

    /// Copy the shared file into private storage. Clean up copies in AirRec's
    /// own inbox while preserving originals opened in place from Files.
    static func importShared(from url: URL) throws {
        defer {
            if isImportInbox(url.deletingLastPathComponent()) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        try importFile(from: url)
        NotificationCenter.default.post(name: didImport, object: nil)
    }

    private static func isImportInbox(_ directory: URL) -> Bool {
        let files = FileManager.default
        let parent = directory.standardizedFileURL.resolvingSymlinksInPath()
        if let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first,
           parent == documents.appendingPathComponent("Inbox", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath() {
            return true
        }
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let temporaryInbox = files.temporaryDirectory.appendingPathComponent(bundleID + "-Inbox", isDirectory: true)
        return parent == temporaryInbox.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func remove() {
        try? FileManager.default.removeItem(at: storedURL)
    }

    /// Reject anything the mount could not use, so the failure lands at import
    /// time with a clear message instead of surfacing later as an opaque error
    /// from deep inside the mount.
    ///
    /// The check is the parser the mount itself uses, so a file that passes
    /// here is one the mount can read. The plist is only inspected to explain
    /// a rejection.
    static func validate(_ data: Data) throws {
        if parsesAsRemotePairing(data) { return }

        let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = plist as? [String: Any] else {
            throw DDIError.invalidPairingFile(L10n.t(.pairingNotPropertyList))
        }
        if dict["HostID"] != nil || dict["HostCertificate"] != nil {
            throw DDIError.invalidPairingFile(L10n.t(.pairingLockdownRecord))
        }
        throw DDIError.invalidPairingFile(L10n.t(.pairingMissingRemoteKeys))
    }

    private static func parsesAsRemotePairing(_ data: Data) -> Bool {
        var handle: OpaquePointer?
        let err = data.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return rp_pairing_file_from_bytes(base, UInt(raw.count), &handle)
        }
        if let err { idevice_error_free(err) }
        if let handle { rp_pairing_file_free(handle) }
        return err == nil && handle != nil
    }
}
