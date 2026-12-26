import SwiftUI

/// iPhone Duo chrome that exists only in the iOS 27.1 SDK.
/// Older SDKs compile the fallbacks and still resize from the window.
enum TaktDuoChrome {
    static func reservedFrames(in proxy: GeometryProxy) -> (divisions: [CGRect], occlusions: [CGRect]) {
        #if canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            return (
                proxy.reservedRegions(kind: .division).map(\.frame),
                proxy.reservedRegions(kind: .occlusion).map(\.frame)
            )
        }
        #endif
        return ([], [])
    }

    static func verticalBarEdge(from edge: HorizontalEdge?) -> TaktWindowLayout.VerticalBarEdge? {
        switch edge {
        case .leading: return .leading
        case .trailing: return .trailing
        case nil: return nil
        }
    }
}

/// Reads the system’s vertical bar edge when the SDK provides it.
struct TaktVerticalBarReader<Content: View>: View {
    @ViewBuilder var content: (TaktWindowLayout.VerticalBarEdge?) -> Content

    var body: some View {
        #if canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            TaktVerticalBarReaderAvailable(content: content)
        } else {
            content(nil)
        }
        #else
        content(nil)
        #endif
    }
}

#if canImport(SwiftUI, _version: 8.0.85)
@available(iOS 27.1, *)
private struct TaktVerticalBarReaderAvailable<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    @ViewBuilder var content: (TaktWindowLayout.VerticalBarEdge?) -> Content

    var body: some View {
        content(TaktDuoChrome.verticalBarEdge(from: toolbarVerticalEdge))
    }
}
#endif

/// Laptop pose is the only fold that splits the app. Book pose and a flat display keep the single layout.
struct TaktFoldSplit<Single: View, Primary: View, Secondary: View>: View {
    @ViewBuilder var single: () -> Single
    @ViewBuilder var primary: () -> Primary
    @ViewBuilder var secondary: () -> Secondary

    var body: some View {
        GeometryReader { geo in
            let divisions = TaktDuoChrome.reservedFrames(in: geo).divisions
            Group {
                if TaktWindowLayout.usesLaptopSplit(divisions) {
                    TaktTalkArrangement {
                        primary()
                    } secondary: {
                        secondary()
                    }
                } else {
                    single()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Two-pane talk layout. Uses an arrangement view on iOS 27.1 so a partial fold keeps each pane on its own side.
struct TaktTalkArrangement<Primary: View, Secondary: View>: View {
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary

    var body: some View {
        #if canImport(SwiftUI, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            ArrangementView {
                primary
            } secondary: {
                secondary
            }
            .arrangementViewStyle(.split)
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height {
                HStack(alignment: .center, spacing: 28) {
                    primary
                    secondary
                }
            } else {
                VStack(spacing: 20) {
                    primary
                    secondary
                }
            }
        }
    }
}
