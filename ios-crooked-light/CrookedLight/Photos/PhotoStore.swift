import Photos
import UIKit

/// Where shots go: the photo library, in a "Crooked Light" album where iOS allows one, plus the app's own list of
/// what it saved (Android 1016 lists its own MediaStore entries the same way: only what the app saved itself).
///
/// Access: the standard Photos prompt at the first save. With full access the album is created and used; with
/// limited access iOS still lets the app read back everything it saved (so the gallery and viewer work), but apps
/// can't create albums there. Shooting never waits on the answer: a refusal keeps the shot nowhere and says so.
final class PhotoStore {
    static let shared = PhotoStore()
    static let albumName = "Crooked Light"

    /// One press of the shutter: the original, and the Look copy if a Look was on (Android Shots.group).
    struct Shot: Codable, Equatable {
        let name: String
        var original: String?   // PHAsset local identifiers
        var copy: String?
        var date: Date
        /// What the viewer shows: the Look copy if there is one, otherwise the original.
        var shown: String? { copy ?? original }
        /// What Edit opens: the original (the Look is redone from its recipe).
        var editTarget: String? { original ?? copy }
        var deleteTargets: [String] { [original, copy].compactMap { $0 } }
    }

    static let key = "shots1"
    private var key: String { Self.key }
    private(set) var shots: [Shot] = []

    private init() {
        if let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode([Shot].self, from: d) { shots = s }
    }

    private func persist() { if let d = try? JSONEncoder().encode(shots) { UserDefaults.standard.set(d, forKey: key) } }

    var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    /// Reading the library before the first save would make iOS ask at launch: nothing is read until access is given.
    var canRead: Bool { status == .authorized || status == .limited }

    func ensureAccess(_ done: @escaping (Bool) -> Void) {
        switch status {
        case .authorized, .limited: done(true)
        case .notDetermined: PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in DispatchQueue.main.async { done(s == .authorized || s == .limited) } }
        default: done(false)
        }
    }

    /// The album, created on first use where full access allows.
    private func album() -> PHAssetCollection? {
        guard status == .authorized else { return nil }
        let opts = PHFetchOptions(); opts.predicate = NSPredicate(format: "title = %@", PhotoStore.albumName)
        if let a = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: opts).firstObject { return a }
        var id: String?
        try? PHPhotoLibrary.shared().performChangesAndWait {
            id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: PhotoStore.albumName).placeholderForCreatedAssetCollection.localIdentifier
        }
        return id.flatMap { PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject }
    }

    /// Saves JPEG bytes as they are (XMP included) and returns the asset's identifier.
    func save(_ jpeg: Data, name: String) throws -> String {
        var id: String?
        let alb = album()
        try PHPhotoLibrary.shared().performChangesAndWait {
            let req = PHAssetCreationRequest.forAsset()
            let o = PHAssetResourceCreationOptions(); o.originalFilename = name + ".jpg"
            req.addResource(with: .photo, data: jpeg, options: o)
            id = req.placeholderForCreatedAsset?.localIdentifier
            if let a = alb, let ph = req.placeholderForCreatedAsset, let cr = PHAssetCollectionChangeRequest(for: a) { cr.addAssets([ph] as NSArray) }
        }
        guard let i = id else { throw NSError(domain: "CrookedLight", code: 20, userInfo: [NSLocalizedDescriptionKey: "Photos didn't take the picture"]) }
        return i
    }

    func record(_ s: Shot) {
        if let i = shots.firstIndex(where: { $0.name == s.name }) { shots[i] = s } else { shots.insert(s, at: 0) }
        persist()
    }

    func remove(_ s: Shot) { shots.removeAll { $0.name == s.name }; persist() }

    /// Shots whose pictures are still in the library, newest first (deleted elsewhere = gone from the list).
    func live() -> [Shot] {
        guard canRead, !shots.isEmpty else { return [] }
        let ids = shots.flatMap { $0.deleteTargets }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var have = Set<String>()
        found.enumerateObjects { a, _, _ in have.insert(a.localIdentifier) }
        var changed = false
        let out: [Shot] = shots.compactMap { s in
            var t = s
            if let o = t.original, !have.contains(o) { t.original = nil; changed = true }
            if let c = t.copy, !have.contains(c) { t.copy = nil; changed = true }
            return t.shown == nil ? nil : t
        }
        if changed || out.count != shots.count { shots = out; persist() }
        return out.sorted { $0.date > $1.date }
    }

    func asset(_ id: String) -> PHAsset? { guard canRead else { return nil }; return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    func image(_ id: String, size: CGSize, done: @escaping (UIImage?) -> Void) {
        guard let a = asset(id) else { done(nil); return }
        let o = PHImageRequestOptions(); o.deliveryMode = .highQualityFormat; o.isNetworkAccessAllowed = true; o.resizeMode = .exact
        PHImageManager.default().requestImage(for: a, targetSize: size, contentMode: .aspectFill, options: o) { img, _ in done(img) }
    }

    func data(_ id: String, done: @escaping (Data?) -> Void) {
        guard let a = asset(id) else { done(nil); return }
        let o = PHImageRequestOptions(); o.isNetworkAccessAllowed = true; o.version = .current
        PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { d, _, _, _ in done(d) }
    }

    func delete(_ ids: [String], done: @escaping (Bool) -> Void) {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(assets) }) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }
}
