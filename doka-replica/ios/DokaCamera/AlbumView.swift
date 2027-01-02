//
//  AlbumView.swift
//  Doka相机
//
//  相册模块：从相册导入图片、添加多种样式水印、二次构图裁剪，
//  底片保存（原图与编辑版同时留存）。iOS 15 兼容（UIKit 绘制水印）。
//

import SwiftUI
import PhotosUI
import UIKit

// MARK: - 相册导入（PHPicker，iOS 14+）

struct PhotoPicker: UIViewControllerRepresentable {
    var onPick: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.selectionLimit = 0
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([UIImage]) -> Void
        init(onPick: @escaping ([UIImage]) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else { return }
            var images: [UIImage] = []
            let group = DispatchGroup()
            for result in results {
                group.enter()
                result.itemProvider.loadObject(ofClass: UIImage.self) { object, _ in
                    if let img = object as? UIImage { images.append(img) }
                    group.leave()
                }
            }
            group.notify(queue: .main) { [onPick] in onPick(images) }
        }
    }
}

// MARK: - 相册视图

struct AlbumView: View {
    @State private var imported: [UIImage] = []
    @State private var showPicker = false
    @State private var editingImage: UIImage?
    @State private var showEditor = false
    @State private var savedAssets: [PhotoAsset] = []

    private let columns = [GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2)]

    var body: some View {
        NavigationView {
            Group {
                if imported.isEmpty && savedAssets.isEmpty {
                    emptyState
                } else {
                    scrollView
                }
            }
            .navigationTitle("相册")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showPicker = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showPicker) {
                PhotoPicker { images in imported.append(contentsOf: images) }
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $showEditor) {
                if let img = editingImage {
                    AlbumEditorView(image: img) { edited, original in
                        let stamp = Int(Date().timeIntervalSince1970)
                        ImageStore.save(image: edited)
                        ImageStore.save(image: original)
                        ImageStore.recent.insert(PhotoAsset(
                            originalName: "导入_原图_\(stamp).jpg",
                            filteredName: "导入_编辑_\(stamp).jpg",
                            presetName: "相册编辑",
                            originalData: original.jpegData(compressionQuality: 0.95),
                            filteredData: edited.jpegData(compressionQuality: 0.95)), at: 0)
                        savedAssets = ImageStore.recentAssets()
                    }
                }
            }
            .onAppear { savedAssets = ImageStore.recentAssets() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 52))
                .foregroundColor(.secondary)
            Text("相册还是空的")
                .font(.system(size: 17, weight: .semibold))
            Text("点击右上角 + 从相册导入图片，\n或去相机拍摄，原图与滤镜版会自动保存到这里。")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button { showPicker = true } label: {
                Text("导入图片")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 24).padding(.vertical, 10)
                    .background(AppTheme.accent, in: Capsule())
                    .foregroundColor(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scrollView: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(imported.enumerated()), id: \.offset) { _, img in
                    Button { openEditor(img) } label: {
                        Image(uiImage: img)
                            .resizable().scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fill)
                            .clipped()
                    }
                    .buttonStyle(.plain)
                }
                ForEach(savedAssets) { asset in
                    if let data = asset.filteredData, let img = UIImage(data: data) {
                        Button { openEditor(img) } label: {
                            ZStack(alignment: .bottomLeading) {
                                Image(uiImage: img)
                                    .resizable().scaledToFill()
                                    .frame(minWidth: 0, maxWidth: .infinity)
                                    .aspectRatio(1, contentMode: .fill)
                                    .clipped()
                                Text(asset.presetName)
                                    .font(.system(size: 9))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(.black.opacity(0.5), in: Capsule())
                                    .padding(5)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func openEditor(_ img: UIImage) {
        editingImage = img
        showEditor = true
    }
}

// MARK: - 相册编辑（水印 + 二次构图裁剪）

struct AlbumEditorView: View {
    let image: UIImage
    var onSave: (UIImage, UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var watermark: WatermarkStyle = .none
    @State private var cropRatio: CGFloat = 0 // 0 = 原始

    private let ratios: [(String, CGFloat)] = [
        ("原始", 0), ("1:1", 1), ("4:3", 4.0 / 3.0), ("3:4", 3.0 / 4.0), ("16:9", 16.0 / 9.0)
    ]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                controls
            }
            .navigationTitle("编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let result = renderFinal()
                        onSave(result, image)
                        dismiss()
                    }
                }
            }
        }
    }

    private var preview: some View {
        ZStack {
            if let cropped = croppedImage(aspect: cropRatio > 0 ? cropRatio : nil) {
                Image(uiImage: cropped).resizable().scaledToFit()
            } else {
                Image(uiImage: image).resizable().scaledToFit()
            }
            watermarkPreview
        }
    }

    @ViewBuilder
    private var watermarkPreview: some View {
        switch watermark {
        case .none:
            EmptyView()
        case .dateLocation:
            VStack {
                Spacer()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.dateString)
                            .font(.system(size: 13, weight: .semibold))
                        Text("中国 · 衢州")
                            .font(.system(size: 11))
                    }
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    Spacer()
                    Text("Doka相机")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.6), radius: 2)
                }
                .padding(14)
            }
        case .minimalLogo:
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Text("D O K A")
                        .font(.system(size: 14, weight: .thin, design: .monospaced))
                        .foregroundColor(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.5), radius: 2)
                }
                .padding(16)
            }
        case .classicFrame:
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color.white.opacity(0.85), lineWidth: 6)
                .padding(10)
        case .verticalText:
            HStack {
                Spacer()
                Text("Doka相机 · 记录此刻")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .rotationEffect(.degrees(-90))
                    .padding(.trailing, 6)
            }
        }
    }

    private static let dateString: String = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f.string(from: Date())
    }()

    private var controls: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("水印样式").font(.system(size: 13, weight: .semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(WatermarkStyle.allCases) { style in
                            Button { watermark = style } label: {
                                Text(style.rawValue)
                                    .font(.system(size: 12))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(watermark == style ? AppTheme.accent : AppTheme.card,
                                                in: Capsule())
                                    .foregroundColor(watermark == style ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("二次构图").font(.system(size: 13, weight: .semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(ratios.enumerated()), id: \.offset) { _, item in
                            let (label, ratio) = item
                            Button { cropRatio = ratio } label: {
                                Text(label)
                                    .font(.system(size: 12))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(cropRatio == ratio ? AppTheme.accent : AppTheme.card,
                                                in: Capsule())
                                    .foregroundColor(cropRatio == ratio ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
    }

    private func croppedImage(aspect: CGFloat?) -> UIImage? {
        guard let aspect, aspect > 0 else { return nil }
        let w = image.size.width, h = image.size.height
        var cropW = w, cropH = w / aspect
        if cropH > h { cropH = h; cropW = h * aspect }
        let rect = CGRect(x: (w - cropW) / 2, y: (h - cropH) / 2, width: cropW, height: cropH)
        guard let cg = image.cgImage?.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// UIKit 绘制最终图像（底图 + 水印），iOS 15 兼容。
    private func renderFinal() -> UIImage {
        let base = croppedImage(aspect: cropRatio > 0 ? cropRatio : nil) ?? image
        let size = base.size
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            base.draw(in: CGRect(origin: .zero, size: size))
            drawWatermark(into: ctx, size: size)
        }
    }

    private func drawWatermark(into ctx: UIGraphicsImageRendererContext, size: CGSize) {
        func text(_ s: String, _ font: UIFont, _ color: UIColor, at point: CGPoint) {
            let sh = NSShadow()
            sh.shadowColor = UIColor.black.withAlphaComponent(0.6)
            sh.shadowBlurRadius = 2
            sh.shadowOffset = CGSize(width: 0, height: 1)
            (s as NSString).draw(at: point, withAttributes: [
                .font: font, .foregroundColor: color, .shadow: sh
            ])
        }
        switch watermark {
        case .none:
            break
        case .dateLocation:
            text(Self.dateString, .systemFont(ofSize: 13, weight: .semibold), .white,
                 CGPoint(x: 14, y: size.height - 44))
            text("中国 · 衢州", .systemFont(ofSize: 11), .white,
                 CGPoint(x: 14, y: size.height - 26))
            text("Doka相机", .systemFont(ofSize: 12, weight: .semibold), .white,
                 CGPoint(x: size.width - 70, y: size.height - 26))
        case .minimalLogo:
            text("D O K A", .monospacedSystemFont(ofSize: 14, weight: .thin),
                 .white.withAlphaComponent(0.85),
                 CGPoint(x: size.width - 90, y: size.height - 30))
        case .classicFrame:
            ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            ctx.cgContext.setLineWidth(6)
            ctx.cgContext.stroke(CGRect(x: 10, y: 10, width: size.width - 20, height: size.height - 20))
        case .verticalText:
            text("Doka相机 · 记录此刻", .systemFont(ofSize: 13, weight: .medium), .white,
                 CGPoint(x: size.width - 130, y: size.height / 2))
        }
    }
}