#if os(iOS)
import Foundation
import WebKit
import SwiftUI
import UIKit

/// Apenas o fragmento HTML fornecido em groundingMetadata.searchEntryPoint.
/// JavaScript, armazenamento persistente, recursos remotos e redirecionamentos automáticos ficam desativados.
struct SearchSuggestions: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Delegate { Delegate() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        let page = """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
        <style>html,body{margin:0;padding:0;background:transparent}</style>
        </head><body>\(html)</body></html>
        """
        view.loadHTMLString(page, baseURL: nil)
    }

    final class Delegate: NSObject, WKNavigationDelegate {
        var loaded: String?
        @MainActor func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                                decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            if navigationAction.navigationType == .other && url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated, let url, url.scheme == "https",
               url.user == nil, url.password == nil, url.host != nil {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        }
    }
}
#endif
