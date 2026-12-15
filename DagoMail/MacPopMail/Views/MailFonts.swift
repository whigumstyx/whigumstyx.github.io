import SwiftUI

/// A typeface the reader can pick for mail text or for the mailbox chrome.
enum MailTypeface: String, CaseIterable, Identifiable {
    case system
    case newYork
    case georgia
    case palatino
    case baskerville
    case times
    case avenirNext
    case helveticaNeue
    case gillSans
    case futura
    case menlo
    case americanTypewriter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .newYork: return "New York"
        case .georgia: return "Georgia"
        case .palatino: return "Palatino"
        case .baskerville: return "Baskerville"
        case .times: return "Times New Roman"
        case .avenirNext: return "Avenir Next"
        case .helveticaNeue: return "Helvetica Neue"
        case .gillSans: return "Gill Sans"
        case .futura: return "Futura"
        case .menlo: return "Menlo"
        case .americanTypewriter: return "American Typewriter"
        }
    }

    /// Family name for SwiftUI `.custom`. Nil keeps the system font.
    var familyName: String? {
        switch self {
        case .system: return nil
        case .newYork: return "New York"
        case .georgia: return "Georgia"
        case .palatino: return "Palatino"
        case .baskerville: return "Baskerville"
        case .times: return "Times New Roman"
        case .avenirNext: return "Avenir Next"
        case .helveticaNeue: return "Helvetica Neue"
        case .gillSans: return "Gill Sans"
        case .futura: return "Futura"
        case .menlo: return "Menlo"
        case .americanTypewriter: return "American Typewriter"
        }
    }

    /// CSS stack for HTML mail. Inline styles in the message can still override this.
    var cssFamily: String {
        switch self {
        case .system:
            return "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"
        case .newYork:
            return "\"New York\", \"Iowan Old Style\", Georgia, serif"
        case .georgia:
            return "Georgia, serif"
        case .palatino:
            return "Palatino, \"Palatino Linotype\", serif"
        case .baskerville:
            return "Baskerville, serif"
        case .times:
            return "\"Times New Roman\", Times, serif"
        case .avenirNext:
            return "\"Avenir Next\", Avenir, sans-serif"
        case .helveticaNeue:
            return "\"Helvetica Neue\", Helvetica, Arial, sans-serif"
        case .gillSans:
            return "\"Gill Sans\", sans-serif"
        case .futura:
            return "Futura, sans-serif"
        case .menlo:
            return "Menlo, monospace"
        case .americanTypewriter:
            return "\"American Typewriter\", serif"
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard let familyName else {
            return .system(size: size, weight: weight)
        }
        return .custom(familyName, size: size).weight(weight)
    }

    static func stored(_ raw: String) -> MailTypeface {
        MailTypeface(rawValue: raw) ?? .system
    }
}

enum MailFontKind {
    static let emailKey = "dagoMail.emailFont"
    static let chromeKey = "dagoMail.chromeFont"
}

/// Toolbar menu that stores one typeface choice.
struct MailFontPicker: View {
    let title: String
    @Binding var selection: String

    var body: some View {
        Menu {
            ForEach(MailTypeface.allCases) { face in
                Button {
                    selection = face.rawValue
                } label: {
                    if selection == face.rawValue {
                        Label(face.title, systemImage: "checkmark")
                    } else {
                        Text(face.title)
                    }
                }
            }
        } label: {
            Text(title)
                .font(MailTypeface.stored(selection).font(size: 13))
        }
        .help(title)
    }
}
