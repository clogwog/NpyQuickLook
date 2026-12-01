import Foundation
import QuickLookUI
import UniformTypeIdentifiers

/// Data-based Quick Look preview: renders the array(s) to HTML with PNG attachments.
@objc(PreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let doc = NpyDocument.load(url: request.fileURL)
        let page = HTMLRenderer.render(doc)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 900, height: 800)) { reply in
            reply.stringEncoding = .utf8
            reply.attachments = page.images.mapValues { QLPreviewReplyAttachment(data: $0, contentType: .png) }
            return Data(page.html.utf8)
        }
    }
}
