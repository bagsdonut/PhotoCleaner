import Photos
import SwiftUI

@MainActor
final class Library: ObservableObject {
    @Published var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var queue: [PHAsset] = []     // ещё не разобранные
    @Published private(set) var marked: [PHAsset] = []    // помеченные на удаление
    @Published private(set) var markedBytes: Int64 = 0
    @Published private(set) var history: [(asset: PHAsset, delete: Bool)] = []

    private var keptIDs = Set(UserDefaults.standard.stringArray(forKey: "kept") ?? [])
    private var markedIDs = Set(UserDefaults.standard.stringArray(forKey: "marked") ?? [])

    func start() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        if status == .authorized || status == .limited { load() }
    }

    func load() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .image, options: options)

        var newQueue: [PHAsset] = []
        var newMarked: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            let id = asset.localIdentifier
            if self.markedIDs.contains(id) {
                newMarked.append(asset)
            } else if !self.keptIDs.contains(id) {
                newQueue.append(asset)
            }
        }
        queue = newQueue
        marked = newMarked
        markedBytes = newMarked.reduce(0) { $0 + size(of: $1) }
        history = []
    }

    func decide(_ asset: PHAsset, delete: Bool) {
        guard queue.first?.localIdentifier == asset.localIdentifier else { return }
        queue.removeFirst()
        if delete {
            marked.append(asset)
            markedIDs.insert(asset.localIdentifier)
            markedBytes += size(of: asset)
        } else {
            keptIDs.insert(asset.localIdentifier)
        }
        history.append((asset, delete))
        save()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        if last.delete {
            unmark(last.asset)
        } else {
            keptIDs.remove(last.asset.localIdentifier)
        }
        queue.insert(last.asset, at: 0)
        save()
    }

    // Передумали на экране проверки: фото остаётся
    func keep(_ asset: PHAsset) {
        unmark(asset)
        keptIDs.insert(asset.localIdentifier)
        history.removeAll { $0.asset.localIdentifier == asset.localIdentifier }
        save()
    }

    // Удаляет все помеченные разом: iOS спросит подтверждение один раз
    func deleteMarked() async {
        let assets = marked
        guard !assets.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
        } catch {
            return // пользователь нажал «Не разрешать»
        }
        marked = []
        markedIDs = []
        markedBytes = 0
        history = []
        save()
    }

    func reviewKeptAgain() {
        keptIDs = []
        save()
        load()
    }

    private func unmark(_ asset: PHAsset) {
        marked.removeAll { $0.localIdentifier == asset.localIdentifier }
        markedIDs.remove(asset.localIdentifier)
        markedBytes -= size(of: asset)
    }

    private func save() {
        UserDefaults.standard.set(Array(keptIDs), forKey: "kept")
        UserDefaults.standard.set(Array(markedIDs), forKey: "marked")
    }

    // Примерный размер файла (для счётчика мегабайт)
    private func size(of asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(0) {
            $0 + (($1.value(forKey: "fileSize") as? Int64) ?? 0)
        }
    }
}
