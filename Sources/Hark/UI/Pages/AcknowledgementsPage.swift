import AppKit
import SwiftUI
import HarkCore

/// Acknowledgements page (General › Acknowledgements): Hark's own licence, the
/// models it downloads and the code and fonts it ships, with each licence's
/// full text.
///
/// The texts are copied verbatim into `Resources/Licenses` (fonts: next to
/// them in `Resources/Fonts`). The code list is what is linked into the
/// shipped app, which is not everything in Package.resolved: swift-syntax only
/// builds macros, swift-asn1 is not linked, and FluidAudio is built without its
/// text-to-speech, diarization and text normalizer (see Package.swift). Check a
/// dependency change against a release build (`strings` on the binary) and
/// update the list and texts together.
struct AcknowledgementsPage: View {
    @EnvironmentObject private var router: Router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Rows whose licence text is showing.
    @State private var expanded: Set<String>

    /// `expanded` is for snapshots; the app opens the page with every row closed.
    init(expanded: Set<String> = []) {
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        PageScaffold(title: "Acknowledgements",
                     subtitle: "Hark is free and open source, and built on the work of others.") {
            Button {
                router.route = .general
            } label: {
                Label("General", systemImage: "chevron.left")
            }
            .buttonStyle(.harkLink)
        } content: {
            CardSection("Hark") {
                creditRow(Credits.hark)
            }
            CardSection("Speech models") {
                ForEach(Array(Credits.speech.enumerated()), id: \.element.id) { index, credit in
                    if index > 0 { RowDivider() }
                    creditRow(credit)
                }
            }
            CardSection("Cleanup models") {
                ForEach(Array(Credits.cleanup.enumerated()), id: \.element.id) { index, credit in
                    if index > 0 { RowDivider() }
                    creditRow(credit)
                }
            }
            footnote("Models are downloaded unmodified from Hugging Face when you pick them, and aren't part of Hark's code. The speech models are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), the Qwen3 models under [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0).")
            CardSection("Code") {
                ForEach(Array(Credits.code.enumerated()), id: \.element.id) { index, credit in
                    if index > 0 { RowDivider() }
                    creditRow(credit)
                }
            }
            CardSection("Fonts") {
                ForEach(Array(Credits.fonts.enumerated()), id: \.element.id) { index, credit in
                    if index > 0 { RowDivider() }
                    creditRow(credit)
                }
            }
        }
        .animation(Theme.Motion.layout(reduceMotion: reduceMotion), value: expanded)
    }

    // MARK: Rows

    private func creditRow(_ credit: Credit) -> some View {
        let isOpen = expanded.contains(credit.id)
        let expandable = !credit.texts.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HoverRow(minHeight: 52) { _ in
                VStack(alignment: .leading, spacing: 2) {
                    Text(credit.name).textStyle(.body)
                    Text(credit.detail)
                        .textStyle(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Space.m)
                StatusPill(credit.licence)
                IconButton(systemName: "arrow.up.right", help: "Open \(credit.url.host() ?? "website")") {
                    NSWorkspace.shared.open(credit.url)
                }
                if expandable {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.ink3)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if expandable { toggle(credit.id) } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(expandable ? .isButton : [])
            .accessibilityValue(expandable ? (isOpen ? "Licence shown" : "Licence hidden") : "")
            .accessibilityAction(named: "Open website") { NSWorkspace.shared.open(credit.url) }

            if isOpen {
                licenceText(credit)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
    }

    private func licenceText(_ credit: Credit) -> some View {
        let text = credit.texts
            .map { HarkResources.text($0.name, in: $0.folder) ?? "(\($0.name) licence text missing from this build)" }
            .joined(separator: "\n\n" + String(repeating: "-", count: 40) + "\n\n")
        return ScrollView(.vertical) {
            Text(text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.ink2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Space.m)
        }
        .frame(height: 220)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }

    private func footnote(_ markdown: LocalizedStringKey) -> some View {
        Text(markdown)
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.ink2)
            .tint(Theme.emberText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, -Theme.Space.m)
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }
}

// MARK: - Credits

/// One entry: what it is, who made it, its licence, and the bundled licence
/// and notice files shown when the row is opened.
struct Credit: Identifiable {
    struct TextFile {
        let name: String
        var folder = "Licenses"
    }

    let id: String
    let name: String
    let detail: String
    let licence: String
    let url: URL
    var texts: [TextFile] = []
}

enum Credits {
    private static func url(_ string: String) -> URL { URL(string: string)! }
    private static func files(_ names: String...) -> [Credit.TextFile] { names.map { Credit.TextFile(name: $0) } }

    static let hark = Credit(
        id: "hark", name: "Hark", detail: "© 2026 Tejas Gorla.", licence: "MIT",
        url: url("https://github.com/tejgor/hark"), texts: files("Hark"))

    /// One per speech model in `ModelCatalog.speech`; the switch makes a new
    /// model fail to compile until it has a credit.
    static var speech: [Credit] { ModelCatalog.speech.map { credit(for: $0.id) } }

    static func credit(for model: SpeechModelID) -> Credit {
        let name = ModelCatalog.speechSpec(for: model).name
        func make(_ detail: String, _ repo: String) -> Credit {
            Credit(id: "speech." + model.rawValue, name: name, detail: detail, licence: "CC BY 4.0",
                   url: url("https://huggingface.co/" + repo))
        }
        switch model {
        case .phonon2:
            return make("© Fermion Research. Derived from NVIDIA's Parakeet TDT 0.6B v3 (© NVIDIA Corporation).",
                        "FermionResearch/Phonon-2-CoreML")
        case .parakeetV2:
            return make("© NVIDIA Corporation. Core ML conversion by Fluid Inference.",
                        "FluidInference/parakeet-tdt-0.6b-v2-coreml")
        case .parakeetV3:
            return make("© NVIDIA Corporation. Core ML conversion by Fluid Inference.",
                        "FluidInference/parakeet-tdt-0.6b-v3-coreml")
        case .parakeetUltra:
            return make("© Moondream, post-trained from NVIDIA's Parakeet TDT 0.6B v3 (© NVIDIA Corporation). Core ML conversion by Fluid Inference.",
                        "FluidInference/parakeet-ultra-coreml")
        case .parakeet110m:
            return make("© NVIDIA Corporation. Core ML conversion by Fluid Inference.",
                        "FluidInference/parakeet-tdt-ctc-110m-coreml")
        }
    }

    static let cleanup: [Credit] = [
        Credit(id: "cleanup.qwen3", name: "Qwen3 0.6B, 1.7B and 4B",
               detail: "© Alibaba Cloud (Qwen team). 4-bit MLX conversions by the MLX Community.",
               licence: "Apache 2.0", url: url("https://huggingface.co/Qwen")),
    ]

    static let code: [Credit] = [
        Credit(id: "eventsource", name: "EventSource", detail: "© Mattt.", licence: "MIT",
               url: url("https://github.com/mattt/EventSource"), texts: files("EventSource")),
        Credit(id: "fluidaudio", name: "FluidAudio",
               detail: "© Fluid Inference. Includes fastcluster (© Daniel Müllner, © Google; BSD).",
               licence: "Apache 2.0", url: url("https://github.com/FluidInference/FluidAudio"),
               texts: files("FluidAudio", "fastcluster")),
        Credit(id: "mlx-swift", name: "MLX Swift",
               detail: "© ml-explore and Apple. Includes MLX, MLX C, {fmt} (MIT), JSON for Modern C++ (MIT) and metal-cpp (© Apple, Apache 2.0).",
               licence: "MIT", url: url("https://github.com/ml-explore/mlx-swift"),
               texts: files("mlx-swift", "mlx", "mlx-c", "fmt", "nlohmann-json", "metal-cpp")),
        Credit(id: "mlx-swift-lm", name: "MLX Swift LM",
               detail: "© ml-explore. Includes XGrammar (Apache 2.0) with PicoJSON (BSD) and DLPack (Apache 2.0).",
               licence: "MIT", url: url("https://github.com/ml-explore/mlx-swift-lm"),
               texts: files("mlx-swift-lm", "xgrammar", "xgrammar-NOTICE", "picojson", "dlpack")),
        Credit(id: "phonon-coreml", name: "phonon-coreml", detail: "© Fermion Research.", licence: "Apache 2.0",
               url: url("https://github.com/fermionresearch/phonon-coreml"), texts: files("phonon-coreml-NOTICE", "phonon-coreml")),
        Credit(id: "sparkle", name: "Sparkle",
               detail: "© Andy Matuschak, Elgato Systems, Kornel Lesiński, Mayur Pawashe and others. Includes bsdiff (BSD), sais-lite (MIT) and ed25519 (zlib).",
               licence: "MIT", url: url("https://sparkle-project.org"), texts: files("Sparkle")),
        Credit(id: "swift-collections", name: "Swift Collections", detail: "© Apple Inc. and the Swift project authors.",
               licence: "Apache 2.0", url: url("https://github.com/apple/swift-collections"), texts: files("swift-collections")),
        Credit(id: "swift-crypto", name: "Swift Crypto", detail: "© Apple Inc. and the SwiftCrypto project authors.",
               licence: "Apache 2.0", url: url("https://github.com/apple/swift-crypto"), texts: files("swift-crypto-NOTICE", "swift-crypto")),
        Credit(id: "swift-huggingface", name: "Swift Hugging Face", detail: "© Hugging Face SAS.", licence: "Apache 2.0",
               url: url("https://github.com/huggingface/swift-huggingface"), texts: files("swift-huggingface")),
        Credit(id: "swift-jinja", name: "Swift Jinja", detail: "© Hugging Face SAS.", licence: "Apache 2.0",
               url: url("https://github.com/huggingface/swift-jinja"), texts: files("swift-jinja")),
        Credit(id: "swift-numerics", name: "Swift Numerics", detail: "© Apple Inc. and the Swift project authors.",
               licence: "Apache 2.0", url: url("https://github.com/apple/swift-numerics"), texts: files("swift-numerics")),
        Credit(id: "swift-transformers", name: "Swift Transformers", detail: "© Hugging Face SAS.", licence: "Apache 2.0",
               url: url("https://github.com/huggingface/swift-transformers"), texts: files("swift-transformers")),
        Credit(id: "yyjson", name: "yyjson", detail: "© YaoYuan.", licence: "MIT",
               url: url("https://github.com/ibireme/yyjson"), texts: files("yyjson")),
    ]

    static let fonts: [Credit] = [
        Credit(id: "fraunces", name: "Fraunces", detail: "© The Fraunces Project Authors.", licence: "OFL 1.1",
               url: url("https://github.com/undercasetype/Fraunces"),
               texts: [Credit.TextFile(name: "Fraunces-OFL", folder: "Fonts")]),
        Credit(id: "plus-jakarta-sans", name: "Plus Jakarta Sans", detail: "© The Plus Jakarta Sans Project Authors.",
               licence: "OFL 1.1", url: url("https://github.com/tokotype/PlusJakartaSans"),
               texts: [Credit.TextFile(name: "PlusJakartaSans-OFL", folder: "Fonts")]),
    ]
}
