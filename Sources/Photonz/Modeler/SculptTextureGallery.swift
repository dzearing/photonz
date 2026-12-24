import AppKit
import Observation
import PhotonzCore
import PhotonzRender
import SwiftUI

// The textures Texturing lays (`modeler.html`, "Texturing: one brush, many
// textures"): every one at once by the mark it makes, and under them the
// person's own pictures, this document's layers and files, shown the same way.
// Until 2026-12-24 four of them were brushes, and a picture was put on a brush
// from a menu of names in Properties.

// MARK: - What is open, and the person's own

@MainActor
@Observable
final class SculptGallery {
    /// What it opened from, which its popover hangs on.
    enum Place { case brushes, tool, panel }

    /// A picture of the person's own, as a texture.
    struct Own: Identifiable {
        let id: String
        let texture: SculptTexture
        let picture: CGImage?
        /// The layer it was made of, as it was then; nil for a file.
        let layer: Layer?
    }

    /// What a tile takes.
    enum Tile: Hashable {
        case made(SculptTextureKind)
        case own(String)
        case choose
    }

    static let columns = 5

    private(set) var place: Place?
    private(set) var highlight: Tile?
    /// The document's layers there is something in to press, topmost first.
    private(set) var layers: [Own] = []
    /// The files chosen since the app opened, the last first.
    private(set) var files: [Own] = []
    /// The one last taken, which stays in hand as it was when its layer
    /// changes or goes.
    private var taken: Own?
    @ObservationIgnored private var making: Task<Void, Never>?
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private weak var sculpting: ModelerSculpting?

    var own: [Own] { layers + files }
    var tiles: [Tile] { SculptTextureKind.allCases.map(Tile.made) + own.map { .own($0.id) } + [.choose] }

    func open(at place: Place, for sculpting: ModelerSculpting) {
        guard sculpting.desk.tool == .texturing else { return }
        self.sculpting = sculpting
        self.place = place
        highlight = nil
        SculptSamples.shared.startTextures()
        readLayers()
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.took(event) ?? false } ? nil : event
        }
    }

    /// Closes it; with `from`, only if that is where it hangs.
    func close(_ from: Place? = nil) {
        guard place != nil, from == nil || from == place else { return }
        place = nil
        if let watch = keys { NSEvent.removeMonitor(watch) }
        keys = nil
    }

    func toggle(at place: Place, for sculpting: ModelerSculpting) {
        if self.place == place { close() } else { open(at: place, for: sculpting) }
    }

    func binding(_ place: Place, for sculpting: ModelerSculpting) -> Binding<Bool> {
        Binding(get: { self.place == place }, set: { open in
            if open { self.open(at: place, for: sculpting) } else { self.close(place) }
        })
    }

    func take(_ tile: Tile) {
        guard let sculpting else { return }
        close()
        switch tile {
        case .made(let kind): sculpting.take(.made(kind))
        case .own(let id):
            guard let one = own.first(where: { $0.id == id }) else { return }
            taken = one
            sculpting.take(.own(one.texture))
        case .choose: sculpting.chooseTexture()
        }
    }

    func isInHand(_ tile: Tile, _ texture: SculptTextureChoice) -> Bool {
        switch tile {
        case .made(let kind): texture == .made(kind)
        case .own(let id): own.first { $0.id == id }.map { texture == .own($0.texture) } ?? false
        case .choose: false
        }
    }

    /// The mark `texture` makes; nil until it is made.
    func picture(of texture: SculptTextureChoice) -> CGImage? {
        switch texture {
        case .made(let kind): SculptSamples.shared.textures[kind]
        case .own(let picture): (own + [taken].compactMap { $0 }).first { $0.texture == picture }?.picture
        }
    }

    /// True when it is open and had a use for the key: arrows and Return, its
    /// own letter to close it, Escape. Reached two ways, as the brushes'
    /// chooser is (`SculptChooser.took`).
    func took(_ event: NSEvent) -> Bool {
        guard place != nil, let sculpting, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        let all = tiles
        switch BrushChooserKey(keyCode: event.keyCode) {
        case .arrow(let arrow):
            let from = all.firstIndex { $0 == highlight } ?? all.firstIndex { isInHand($0, sculpting.desk.texture) }
            if let to = BrushLibrary.step(from: from, arrow, count: all.count, columns: Self.columns) { highlight = all[to] }
        case .pick: if let highlight { take(highlight) } else { close() }
        case .close: close()
        case nil:
            guard let letter = event.charactersIgnoringModifiers?.first, let tool = SculptTool.tool(forLetter: letter) else { return false }
            close()
            if tool != .texturing { sculpting.take(tool) }
        }
        return true
    }

    // MARK: The person's own

    func keep(file url: URL, _ texture: SculptTexture) {
        files.removeAll { $0.id == url.path }
        files.insert(Own(id: url.path, texture: texture, picture: SculptSamples.made(.own(texture)), layer: nil), at: 0)
    }

    /// The document's layers as textures, one after another off the main
    /// thread. One that has not changed since is kept.
    private func readLayers() {
        making?.cancel()
        guard let sculpting, let editor = sculpting.controller.editor, let document = editor.document else { return }
        let store = editor.store, had = layers, wanted = sculpting.textureLayers
        making = Task {
            var now: [Own] = []
            for layer in wanted {
                if let same = had.first(where: { $0.layer == layer }) {
                    now.append(same)
                    continue
                }
                let made = await Task.detached(priority: .userInitiated) { () -> (SculptTexture, CGImage?)? in
                    EditorState.sculptTexture(layer: layer.id, of: document, store: store).map { ($0, SculptSamples.made(.own($0))) }
                }.value
                if Task.isCancelled { return }
                guard let (texture, picture) = made else { continue }
                now.append(Own(id: layer.id.uuidString, texture: texture, picture: picture, layer: layer))
                // Shown as each is there, those still to come kept as they were.
                let done = Set(now.map(\.id))
                layers = now + had.filter { !done.contains($0.id) }
            }
            layers = now
        }
    }
}

// MARK: - The gallery

/// Every texture by its picture and name, then the person's own.
struct SculptTextureGrid: View {
    let sculpting: ModelerSculpting

    private static let gap: CGFloat = 6
    private var gallery: SculptGallery { sculpting.gallery }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            section("Textures", SculptTextureKind.allCases.map { .made($0) })
            let mine = gallery.own.map { SculptGallery.Tile.own($0.id) } + [.choose]
            // Two rows and the top of a third: more of them scroll.
            if mine.count > 2 * SculptGallery.columns {
                ScrollView { section("Your Pictures", mine) }.frame(height: 220)
            } else {
                section("Your Pictures", mine)
            }
        }
        .padding(14)
        .fixedSize()
        .playtestField("Textures")
    }

    private func section(_ title: String, _ tiles: [SculptGallery.Tile]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(SculptSamples.textureSize.width), spacing: Self.gap), count: SculptGallery.columns),
                      alignment: .leading, spacing: 8) {
                ForEach(tiles, id: \.self) { tile($0) }
            }
        }
    }

    private func tile(_ tile: SculptGallery.Tile) -> some View {
        let (title, picture, hint): (String, CGImage?, String) = switch tile {
        case .made(let kind): (kind.title, SculptSamples.shared.textures[kind], kind.title)
        case .own(let id): gallery.own.first { $0.id == id }.map { ($0.texture.name, $0.picture, $0.texture.name) } ?? ("", nil, "")
        case .choose: ("Choose File\u{2026}", nil, "White stands up, black does not")
        }
        return SculptTile(title: title, picture: picture, size: SculptSamples.textureSize, isInHand: gallery.isInHand(tile, sculpting.desk.texture),
                          isReached: gallery.highlight == tile, hint: hint, place: "Textures") {
            gallery.take(tile)
        } waiting: {
            if tile == .choose {
                Image(systemName: "photo.badge.plus").font(.system(size: 18))
            } else {
                SculptMarkShape(tool: .texturing).glyph
            }
        }
    }
}

/// The texture in hand in Properties: its picture and name, which open them
/// all.
struct SculptTextureRow: View {
    let sculpting: ModelerSculpting

    var body: some View {
        let texture = sculpting.desk.texture, isOpen = sculpting.gallery.place == .panel
        VideoKit.FieldRow(label: "Texture") {
            Button { sculpting.gallery.toggle(at: .panel, for: sculpting) } label: {
                VideoKit.SelectFace(value: texture.title, size: .small, isOpen: isOpen,
                                    leadPicture: sculpting.gallery.picture(of: texture).map { NSImage(cgImage: $0, size: SculptSamples.textureSize) }, leadIsTile: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Texture")
            .accessibilityValue(texture.title)
            .playtestControl("Texture", detail: texture.title)
            .popover(isPresented: sculpting.gallery.binding(.panel, for: sculpting), arrowEdge: .leading) { SculptTextureGrid(sculpting: sculpting) }
        }
        .panelReadout(texture.title)
    }
}
