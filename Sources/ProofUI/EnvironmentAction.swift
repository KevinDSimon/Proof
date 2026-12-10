import SwiftUI

/// A closure an app sets in the environment, called like a function, as SwiftUI's own
/// `OpenURLAction` is. A bare closure stored in an `@Entry` draws a warning that it may
/// invalidate every view reading it, since SwiftUI can't compare closures.
public struct EnvironmentAction<Input, Output> {
    private let action: @MainActor (Input) -> Output

    public init(_ action: @escaping @MainActor (Input) -> Output) {
        self.action = action
    }

    @MainActor public func callAsFunction(_ input: Input) -> Output {
        action(input)
    }
}
