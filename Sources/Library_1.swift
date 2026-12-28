import Photos
import SwiftUI

@MainActor
final class Library: ObservableObject {
    @Published var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var queue: [PHAsset] = []     // ещё не разобранные
    @Published private(set) var marked: [PHAsset] = []    // помеченные на удаление
    @Published private(set) var isLoading = true
    @Published private var sizes: [String: Int64] = [:]  // размеры помеченных
    @Published private(set) var history: [(asset: PHAsset, delete: Bool)] = []

    var markedBytes: Int64 {
        marked.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) }
    }

    private var keptIDs = Set(UserDefaults.standard.stringArray(forKey: "kept") ?? [])
    private var markedIDs = Set(UserDefaults.standard.stringArray(forKey: "marked") ?? [])

    func start() async {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited { await load() }
    }

    // Запрос по кнопке: приложение уже на экране, окно iOS есть где показать
    func requestAccess() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await start()
    }

    // Галерея читается в фоне, чтобы экран не замирал
    func load() async {
        isLoading = true
        let kept = keptIDs
        let toDelete = markedIDs
        let (newQueue, newMarked) = await Task.detached(priority: .userInitiated) {
            () -> ([PHAsset], [PHAsset]) in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: .image, options: options)

            var queue: [PHAsset] = []
            var marked: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in
                let id = asset.localIdentifier
                if toDelete.contains(id) {
                    marked.append(asset)
                } else if !kept.contains(id) {
                    queue.append(asset)
                }
            }
            return (queue, marked)
        }.value
        queue = newQueue
        marked = newMarked
        history = []
        isLoading = false
        measure(newMarked)
    }

    func decide(_ asset: PHAsset, delete: Bool) {
        guard queue.first?.localIdentifier == asset.localIdentifier else { return }
        queue.removeFirst()
        if delete {
            marked.append(asset)
            markedIDs.insert(asset.localIdentifier)
            measure([asset])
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
        sizes = [:]
        history = []
        save()
    }

    func reviewKeptAgain() {
        keptIDs = []
        save()
        Task { await load() }
    }

    private func unmark(_ asset: PHAsset) {
        marked.removeAll { $0.localIdentifier == asset.localIdentifier }
        markedIDs.remove(asset.localIdentifier)
    }

    private func save() {
        UserDefaults.standard.set(Array(keptIDs), forKey: "kept")
        UserDefaults.standard.set(Array(markedIDs), forKey: "marked")
    }

    // Считает размеры в фоне (для счётчика мегабайт)
    private func measure(_ assets: [PHAsset]) {
        Task.detached(priority: .utility) {
            var found: [String: Int64] = [:]
            for asset in assets {
                found[asset.localIdentifier] = PHAssetResource.assetResources(for: asset).reduce(0) {
                    $0 + (($1.value(forKey: "fileSize") as? Int64) ?? 0)
                }
            }
            let result = found
            await MainActor.run {
                self.sizes.merge(result) { _, new in new }
            }
        }
    }
}
