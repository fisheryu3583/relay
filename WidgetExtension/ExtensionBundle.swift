import SwiftUI
import WidgetKit

@main
struct ExtensionBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        if #available(iOS 18.0, *) {
            ServiceToggleControl()
        }
    }
}
