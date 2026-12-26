import Foundation

private let turkish = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false
/// One text in the two languages the app speaks.
func L(_ en: String, _ tr: String) -> String { turkish ? tr : en }
