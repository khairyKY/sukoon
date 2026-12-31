import Capacitor
import Foundation
import WidgetKit

/// Called by web/index.html: share({feed, token, lang}) once signed in, forget() on sign-out.
@objc(SukoonWidgetPlugin)
public class SukoonWidgetPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "SukoonWidgetPlugin"
    public let jsName = "SukoonWidget"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "share", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "forget", returnType: CAPPluginReturnPromise),
    ]

    @objc func share(_ call: CAPPluginCall) {
        guard let feed = call.getString("feed"), feed.hasPrefix("https://"), let token = call.getString("token"), token.count >= 32 else {
            return call.reject("feed and token are needed")
        }
        save(Store.Link(feed: feed, token: token, lang: call.getString("lang") ?? "en"), call)
    }

    @objc func forget(_ call: CAPPluginCall) { save(nil, call) }

    private func save(_ link: Store.Link?, _ call: CAPPluginCall) {
        do {
            try Store.save(link)
            WidgetCenter.shared.reloadAllTimelines()
            call.resolve()
        } catch { call.reject("This install has no folder shared with the widgets") }
    }
}
