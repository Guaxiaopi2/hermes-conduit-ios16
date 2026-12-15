import SwiftUI

// iOS 16 compatibility: two-argument onChange(of:initial:_:) is iOS 17+.

extension View {
    func onChangeCompat<V: Equatable>(
        of value: V,
        initial: Bool = false,
        perform action: @escaping (V, V) -> Void
    ) -> some View {
        modifier(CompatOnChangeModifier(value: value, initial: initial, action: action))
    }
}

struct CompatOnChangeModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: (V, V) -> Void
    @State private var previous: V
    @State private var didFireInitial = false

    init(value: V, initial: Bool, action: @escaping (V, V) -> Void) {
        self.value = value
        self.initial = initial
        self.action = action
        _previous = State(initialValue: value)
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard initial, !didFireInitial else { return }
                didFireInitial = true
                action(value, value)
            }
            .onChange(of: value) { newValue in
                let old = previous
                previous = newValue
                action(old, newValue)
            }
    }
}
