//
//  ImageStore.swift
//  Doka相机
//
//  底片保存：将原图与滤镜版照片同时写入系统相册。
//

import Photos
import UIKit

enum ImageStore {

    /// 本次运行内保存的最近资产（供相册页展示）。
    static var recent: [PhotoAsset] = []

    static func recentAssets() -> [PhotoAsset] { recent }

    /// 请求相册写入权限并保存一张照片资产（原图 + 滤镜版）。
    static func save(asset: PhotoAsset) {
        recent.insert(asset, at: 0)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                if let data = asset.filteredData, let img = UIImage(data: data) {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }
                if let data = asset.originalData, let img = UIImage(data: data) {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }
            } completionHandler: { success, error in
                if !success {
                    NSLog("Doka 保存失败: \(error?.localizedDescription ?? "unknown")")
                }
            }
        }
    }

    /// 保存单张 UIImage 到相册。
    static func save(image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { _, _ in }
        }
    }
}