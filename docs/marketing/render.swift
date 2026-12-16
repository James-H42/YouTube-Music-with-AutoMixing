// Renders a marketing design (an HTML page) to an image with WebKit.
// Usage: swiftc -O render.swift -o render && ./render page.html out.png WIDTH HEIGHT [SCALE]
// WIDTH and HEIGHT are CSS pixels; SCALE (default 2) multiplies them in the output.
import AppKit
import WebKit

let args = CommandLine.arguments
guard args.count >= 5, let width = Double(args[3]), let height = Double(args[4]) else {
    print("usage: render page.html out.png WIDTH HEIGHT [SCALE]"); exit(2)
}
let scale = args.count > 5 ? Double(args[5]) ?? 2 : 2
let page = URL(fileURLWithPath: args[1]).standardizedFileURL
let output = URL(fileURLWithPath: args[2])

final class Renderer: NSObject, WKNavigationDelegate {
    let view: WKWebView
    init(size: CGSize) {
        let configuration = WKWebViewConfiguration()
        view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        super.init()
        view.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Let images decode and fonts settle before the picture is taken.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.snapshot() }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { print("failed: \(error)"); exit(1) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { print("failed: \(error)"); exit(1) }
    func snapshot() {
        let config = WKSnapshotConfiguration()
        config.rect = view.bounds
        config.snapshotWidth = NSNumber(value: view.bounds.width * scale / (NSScreen.main?.backingScaleFactor ?? 2))
        config.afterScreenUpdates = true
        view.takeSnapshot(with: config) { image, error in
            guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("no image: \(String(describing: error))"); exit(1) }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: output)
            print("wrote \(output.path) \(cg.width)×\(cg.height)")
            exit(0)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
let renderer = Renderer(size: CGSize(width: width, height: height))
window.contentView = renderer.view
window.orderFront(nil)
renderer.view.loadFileURL(page, allowingReadAccessTo: URL(fileURLWithPath: "/"))
app.run()
