import SwiftUI

// iOS 16 compatibility shims for onGeometryChange and safeAreaPadding (iOS 17+).

struct CompatGeometryChangeKey<T: Equatable>: PreferenceKey {
    static var defaultValue: T? { nil }
    static func reduce(value: inout T?, nextValue: () -> T?) {
        if let next = nextValue() { value = next }
    }
}

struct CompatOnGeometryChangeModifier<T: Equatable>: ViewModifier {
    let transform: (GeometryProxy) -> T
    let action: (T) -> Void
    @State private var last: T?

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: CompatGeometryChangeKey<T>.self, value: transform(proxy))
                }
            )
            .onPreferenceChange(CompatGeometryChangeKey<T>.self) { newValue in
                guard let newValue else { return }
                guard last != newValue else { return }
                last = newValue
                DispatchQueue.main.async { action(newValue) }
            }
    }
}

extension View {
    func onGeometryChangeCompat<T: Equatable>(
        for type: T.Type,
        _ transform: @escaping (GeometryProxy) -> T,
        action: @escaping (T) -> Void
    ) -> some View {
        modifier(CompatOnGeometryChangeModifier(transform: transform, action: action))
    }

    @ViewBuilder
    func safeAreaPaddingCompat(_ edges: Edge.Set = .all, _ length: CGFloat) -> some View {
        if edges == .horizontal {
            self
                .safeAreaInset(edge: .leading) { Color.clear.frame(width: length) }
                .safeAreaInset(edge: .trailing) { Color.clear.frame(width: length) }
        } else if edges == .leading {
            self.safeAreaInset(edge: .leading) { Color.clear.frame(width: length) }
        } else if edges == .trailing {
            self.safeAreaInset(edge: .trailing) { Color.clear.frame(width: length) }
        } else {
            self.padding(edges, length)
        }
    }
}
