import Photos
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var library: Library
    @State private var showReview = false

    var body: some View {
        NavigationStack {
            Group {
                switch library.status {
                case .authorized, .limited:
                    cleaner
                case .notDetermined:
                    VStack(spacing: 16) {
                        Text("Чтобы разбирать фото, нужен доступ к галерее")
                            .multilineTextAlignment(.center)
                        Button("Разрешить доступ") {
                            Task { await library.requestAccess() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                default:
                    VStack(spacing: 16) {
                        Text("Нет доступа к фото")
                        Button("Открыть настройки") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Чистка фото")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showReview) { ReviewView() }
        }
        .task { await library.start() }
    }

    @ViewBuilder
    private var cleaner: some View {
        if library.isLoading {
            ProgressView("Читаю галерею…")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 16) {
            Text("Осталось разобрать: \(library.queue.count)")
                .foregroundStyle(.secondary)

            if let asset = library.queue.first {
                SwipeCard(asset: asset) { delete in
                    library.decide(asset, delete: delete)
                }
                .id(asset.localIdentifier)

                HStack {
                    Label("Оставить", systemImage: "arrow.left").foregroundStyle(.green)
                    Spacer()
                    Button { library.undo() } label: {
                        Image(systemName: "arrow.uturn.backward.circle").font(.largeTitle)
                    }
                    .disabled(library.history.isEmpty)
                    Spacer()
                    HStack {
                        Text("Удалить")
                        Image(systemName: "arrow.right")
                    }
                    .foregroundStyle(.red)
                }
            } else {
                Spacer()
                Text("Все фото разобраны 🎉").font(.title2)
                Button("Отменить последнее") { library.undo() }
                    .disabled(library.history.isEmpty)
                Button("Пересмотреть оставленные") { library.reviewKeptAgain() }
                Spacer()
            }

            Button {
                showReview = true
            } label: {
                Text("К удалению: \(library.marked.count) · \(ByteCountFormatter.string(fromByteCount: library.markedBytes, countStyle: .file))")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(library.marked.isEmpty)
        }
        .padding()
    }
}

struct SwipeCard: View {
    let asset: PHAsset
    let onSwipe: (Bool) -> Void   // true = удалить

    @State private var offset: CGSize = .zero
    private let threshold: CGFloat = 120

    var body: some View {
        PhotoView(asset: asset, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .top) {
                if abs(offset.width) > 30 {
                    let delete = offset.width > 0
                    Text(delete ? "УДАЛИТЬ" : "ОСТАВИТЬ")
                        .font(.title.bold())
                        .foregroundColor(.white)
                        .padding()
                        .background(delete ? Color.red : Color.green, in: Capsule())
                        .padding(.top, 24)
                        .opacity(min(abs(offset.width) / threshold, 1))
                }
            }
            .offset(offset)
            .rotationEffect(.degrees(Double(offset.width) / 25))
            .gesture(
                DragGesture()
                    .onChanged { offset = $0.translation }
                    .onEnded { value in
                        let x = value.translation.width
                        if abs(x) > threshold {
                            withAnimation(.easeOut(duration: 0.2)) {
                                offset.width = x > 0 ? 600 : -600
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                onSwipe(x > 0)
                            }
                        } else {
                            withAnimation(.spring()) { offset = .zero }
                        }
                    }
            )
    }
}

struct PhotoView: View {
    let asset: PHAsset
    let contentMode: ContentMode
    var targetSize = CGSize(width: 1200, height: 1600)

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                ProgressView()
            }
        }
        .clipped()
        .onAppear {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true   // фото из iCloud
            options.deliveryMode = .opportunistic
            PHImageManager.default().requestImage(
                for: asset, targetSize: targetSize,
                contentMode: .aspectFit, options: options
            ) { result, _ in
                if let result { image = result }
            }
        }
    }
}

struct ReviewView: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text("Нажмите на фото, чтобы оставить его")
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                    ForEach(library.marked, id: \.localIdentifier) { asset in
                        Button { library.keep(asset) } label: {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(PhotoView(asset: asset, contentMode: .fill,
                                                   targetSize: CGSize(width: 300, height: 300)))
                                .clipped()
                                .contentShape(Rectangle())
                        }
                    }
                }
                .padding(4)
            }
            .navigationTitle("К удалению")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Назад") { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Удалить все", role: .destructive) {
                        Task {
                            await library.deleteMarked()
                            if library.marked.isEmpty { dismiss() }
                        }
                    }
                    .disabled(library.marked.isEmpty)
                }
            }
        }
    }
}
