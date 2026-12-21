import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// `RecordingPreview` (`tools/RecordingPreview.tsx`): the thumbnail of a
/// finished sub-agent's recording with a play button that opens the video
/// full screen. An expired recording shows a notice instead.
struct RecordingPreviewView: View {
    let recording: ToolRecording
    @Environment(AttachmentLoader.self) private var loader: AttachmentLoader?
    @Environment(AttachmentPresenter.self) private var presenter: AttachmentPresenter?
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?

    /// `PREVIEW_HEIGHT` and `DEFAULT_ASPECT` (`previewConstants.ts`).
    private static let height: CGFloat = 128
    private static let width: CGFloat = height * 16 / 9

    // The file name gives Quick Look the type, since the media type alone
    // has no download extension for video.
    private var video: ChatFilePart {
        ChatFilePart(mediaType: "video/mp4", name: L10n.string("tool.recording.fileName") + ".mp4", fileID: recording.fileID)
    }

    private var thumbnailFile: ChatFilePart? {
        recording.thumbnailFileID.map { ChatFilePart(mediaType: "image/jpeg", fileID: $0) }
    }

    var body: some View {
        Group {
            if loader?.state(video) == .expired {
                notice("video.slash", L10n.string("tool.recording.expired"))
            } else {
                ZStack {
                    thumbnailLayer
                    playButton
                }
            }
        }
        .frame(width: Self.width, height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
    }

    @ViewBuilder
    private var thumbnailLayer: some View {
        if let thumbnailFile, let loader {
            switch loader.state(thumbnailFile) {
            case .loaded(let url):
                Group {
                    if let image = thumbnail ?? AttachmentThumbnails.cachedImage(at: url, maxPixelSize: pixelSize) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: Self.width, height: Self.height)
                            .clipped()
                            .accessibilityLabel(L10n.string("tool.recording.thumbnail"))
                    } else {
                        CoderColor.surfaceTertiary
                    }
                }
                .task(id: url) {
                    thumbnail = await AttachmentThumbnails.image(at: url, maxPixelSize: pixelSize)
                }
            case .expired, .failed:
                notice("photo.badge.exclamationmark", L10n.string("tool.recording.thumbnailUnavailable"))
            case .idle, .loading:
                CoderColor.surfaceTertiary.onAppear { loader.load(thumbnailFile) }
            }
        } else {
            CoderColor.surfaceTertiary
        }
    }

    private var pixelSize: CGFloat { Self.width * displayScale }

    private var playButton: some View {
        Button {
            Task { await presenter?.open(video) }
        } label: {
            ZStack {
                Circle().fill(Color.black.opacity(0.6)).frame(width: 40, height: 40)
                if loader?.state(video) == .loading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(presenter == nil)
        .accessibilityLabel(L10n.string("tool.recording.view"))
    }

    private func notice(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12)).accessibilityHidden(true)
            Text(text).coderTextStyle(.caption)
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CoderColor.surfaceTertiary)
    }
}
