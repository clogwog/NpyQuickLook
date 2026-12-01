import Foundation
import NpyCore

// npyview <file.npy|file.npz> [out.html]
// Renders the same HTML the Quick Look extension shows (images inlined), for debugging.
let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: npyview <file.npy|file.npz> [out.html]\n".data(using: .utf8)!)
    exit(2)
}
let doc = NpyDocument.load(url: URL(fileURLWithPath: args[1]))
let page = HTMLRenderer.render(doc) { _, png in "data:image/png;base64," + png.base64EncodedString() }
if args.count >= 3 {
    try page.html.write(toFile: args[2], atomically: true, encoding: .utf8)
} else {
    print(page.html)
}
