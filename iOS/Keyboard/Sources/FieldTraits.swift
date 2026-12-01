import ObjectiveC
import UIKit

/// The kind of field the keyboard is in, as far as a keyboard can tell:
/// its traits. Nothing names a site, a page or one field; two fields of
/// one kind read the same, and fields of different kinds differ in their
/// public traits or in the private `_auxMask` (text view against text
/// field; `activities/2026-12-01-iphone-draft-place.md`).
enum FieldTraits {
    /// The public traits but `keyboardAppearance`, which an app's own theme
    /// can change, and `_auxMask` where it can be read.
    static func signature(of proxy: UITextDocumentProxy) -> String {
        let traits: [Int?] = [
            proxy.autocapitalizationType?.rawValue, proxy.autocorrectionType?.rawValue,
            proxy.spellCheckingType?.rawValue, proxy.smartQuotesType?.rawValue, proxy.smartDashesType?.rawValue,
            proxy.smartInsertDeleteType?.rawValue, proxy.keyboardType?.rawValue, proxy.returnKeyType?.rawValue,
            proxy.enablesReturnKeyAutomatically.map { $0 ? 1 : 0 }, proxy.isSecureTextEntry.map { $0 ? 1 : 0 },
        ]
        var parts = traits.map { $0.map(String.init) ?? "-" }
        parts.append((proxy.textContentType ?? nil)?.rawValue ?? "-")
        parts.append(auxMask(of: proxy).map { String($0, radix: 16) } ?? "-")
        return parts.joined(separator: ",")
    }

    /// `_controllerState._textInputTraits._auxMask` on the proxy
    /// (`_UITextDocumentInterface`): private, read by ivar, nil where the
    /// layout is not the measured one.
    static func auxMask(of proxy: UITextDocumentProxy) -> UInt32? {
        guard let state = object(named: "_controllerState", in: proxy as AnyObject),
              let traits = object(named: "_textInputTraits", in: state),
              let ivar = class_getInstanceVariable(type(of: traits), "_auxMask") else { return nil }
        // Its size from the layout, not the encoding: `NSGetSizeAndAlignment`
        // throws on this union of bit fields (iOS 27 Simulator).
        let offset = ivar_getOffset(ivar)
        var end = class_getInstanceSize(type(of: traits))
        var count: UInt32 = 0
        if let ivars = class_copyIvarList(type(of: traits), &count) {
            for index in 0..<Int(count) where ivar_getOffset(ivars[index]) > offset {
                end = min(end, ivar_getOffset(ivars[index]))
            }
            free(ivars)
        }
        guard end - offset >= MemoryLayout<UInt32>.size else { return nil }
        let base = Unmanaged.passUnretained(traits).toOpaque()
        return base.advanced(by: offset).loadUnaligned(as: UInt32.self)
    }

    private static func object(named name: String, in object: AnyObject) -> AnyObject? {
        guard let ivar = class_getInstanceVariable(type(of: object), name),
              let encoding = ivar_getTypeEncoding(ivar), encoding.pointee == CChar(UInt8(ascii: "@")) else { return nil }
        return object_getIvar(object, ivar) as AnyObject?
    }
}
