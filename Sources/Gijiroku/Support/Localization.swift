import Foundation

/// Look up a user-facing string in Localizable.strings (Japanese is the source language;
/// en.lproj holds the English translations). Interpolations become %@ / %lld in the key.
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key)
}
