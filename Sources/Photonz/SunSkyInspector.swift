import PhotonzRender
import PhotonzCore
import SwiftUI

// MARK: - Sun and Sky, and Exposure
//
// `modeler.html`, "Light: a place, a date and a time". One section sets the
// whole day a modelled solid stands in and one the camera that photographs
// it. The modelling view shows them with nothing picked; the picture shows the
// same two in its Light section. Every value is the document's
// (`DaylightDocument.swift`), one undo step each; Time and Exposure carry the
// light's own key diamonds in a video.

/// Sun and Sky's rows: the day, by place, date and time.
struct SunSkyRows: View {
    @Environment(EditorState.self) private var editorState
    /// The row's button that stands the picture's camera where the modelling
    /// view is; nil on the picture, which has no such view.
    var useThisView: (() -> Void)?

    var body: some View {
        if let day = editorState.daylightShown {
            VStack(alignment: .leading, spacing: 2) {
                SkyRow("Place") { DaylightPlaceButton(place: day.place) }
                SkyRow("Date") { dateField(day) }
                SkyRow("Time", key: .lightHour) { timeField(day) }
                DayStrip(day: day)
                    .padding(.leading, editorState.documentHasTime ? 22 : 0)
                    .padding(.vertical, 4)
                SkyRow("Weather") {
                    VideoKit.Dropdown(label: "Weather", value: day.weather.title, choices: Daylight.Weather.allCases.map { w in
                        .item(w.title, isOn: w == day.weather) { editorState.changeDaylight { $0.weather = w } }
                    })
                }
                .panelReadout(day.weather.title)
                .playtestField("Weather")
                SkyRow("North") { northField(day) }
                    .panelHelp("Where north lies on the model. Turn it to choose which windows the sun finds.")
                if let useThisView {
                    Button("Use This View", action: useThisView)
                        .controlSize(.small)
                        .padding(.top, 6)
                        .panelHelp("The picture is taken from here.")
                        .playtestControl("Use This View", detail: "Sun and Sky")
                }
            }
        }
    }

    private func dateField(_ day: Daylight) -> some View {
        PanelNumberField(
            showing: .number(day.dateWords),
            label: "Date",
            leading: "",
            width: .flexible(least: 60),
            playtest: ("Date", "Sun and Sky"),
            stepEach: { direction, coarse in
                editorState.changeDaylight { $0.dayNumber += direction * (coarse ? 30 : 1) }
            },
            spell: { Daylight.dateWords(dayNumber: Int($0.rounded())) },
            look: .well,
            read: { Daylight.dayNumber(from: $0, year: day.year).map { CGFloat($0) } },
            land: { typed in
                editorState.changeDaylight { $0.dayNumber = Int(typed.rounded()) }
                return nil
            })
            .panelReadout(day.dateWords)
            .playtestField("Date Value")
    }

    private func timeField(_ day: Daylight) -> some View {
        PanelNumberField(
            showing: .number(Daylight.words(hour: day.hour)),
            label: "Time",
            leading: "",
            width: .flexible(least: 60),
            floor: 0,
            ceiling: 24,
            playtest: ("Time", "Sun and Sky"),
            stepEach: { direction, coarse in
                editorState.setSceneLightValue(.lightHour, min(max(day.hour + Double(direction) * (coarse ? 1 : 0.25), 0), 24))
            },
            spell: { Daylight.words(hour: Double($0)) },
            look: .well,
            read: { Daylight.hour(from: $0).map { CGFloat($0) } },
            land: { typed in
                editorState.setSceneLightValue(.lightHour, Double(typed))
                return nil
            })
            .panelReadout(Daylight.words(hour: day.hour))
            .playtestField("Time Value")
    }

    private func northField(_ day: Daylight) -> some View {
        let shown = Int(day.north.rounded())
        return PanelNumberField(
            showing: .number("\(shown)"),
            label: "North",
            leading: "",
            suffix: "\u{00B0}",
            width: .flexible(least: 60),
            wholeNumbers: true,
            playtest: ("North", "Sun and Sky"),
            stepEach: { direction, coarse in
                editorState.changeDaylight { $0.north += Double(direction) * (coarse ? 45 : 5) }
            },
            look: .well,
            land: { typed in
                editorState.changeDaylight { $0.north = Double(typed) }
                return nil
            })
            .panelReadout("\(shown)\u{00B0}")
            .playtestField("North")
    }
}

/// Exposure's rows: the camera that photographs a place.
struct ExposureRows: View {
    @Environment(EditorState.self) private var editorState

    /// What White offers: Auto, then light people know by name.
    static let whites: [(title: String, kelvin: Double?)] = [
        ("Auto", nil), ("Daylight", 5500), ("Cloudy", 6500), ("Lamplight", 2900),
    ]

    static func whiteTitle(_ kelvin: Double?) -> String {
        whites.first { $0.kelvin == kelvin }?.title ?? "\(Int((kelvin ?? 0).rounded())) K"
    }

    var body: some View {
        let photo = editorState.document?.light?.photo ?? .standard
        let stops = editorState.sceneLightValue(.lightExposure) ?? photo.stops
        VStack(alignment: .leading, spacing: 2) {
            SkyRow("Exposure", key: .lightExposure) {
                PanelNumberField(
                    showing: .number(Self.words(stops)),
                    label: "Exposure",
                    leading: "",
                    suffix: photo.ev == nil ? "stops" : "held",
                    width: .flexible(least: 60),
                    floor: CGFloat(LitPhoto.stopsRange.lowerBound),
                    ceiling: CGFloat(LitPhoto.stopsRange.upperBound),
                    playtest: ("Exposure", "Exposure"),
                    stepEach: { direction, coarse in
                        let next = stops + Double(direction) * (coarse ? 1 : 1.0 / 3)
                        editorState.setSceneLightValue(.lightExposure, min(max(next, LitPhoto.stopsRange.lowerBound), LitPhoto.stopsRange.upperBound))
                    },
                    spell: { Self.words(Double($0)) },
                    look: .well,
                    read: { text in Double(text.replacingOccurrences(of: "+", with: "")).map { CGFloat($0) } },
                    land: { typed in
                        editorState.setSceneLightValue(.lightExposure, Double(typed))
                        return nil
                    })
            }
            .contextMenu {
                Toggle("Hold Exposure", isOn: Binding(get: { photo.ev != nil }, set: { _ in editorState.run(.holdExposure) }))
            }
            .panelReadout(Self.words(stops) + (photo.ev == nil ? "" : ", held"))
            .playtestField("Exposure Value")
            .panelHelp("The camera meters itself. This is brighter or darker than it chose.")
            SkyRow("White") {
                VideoKit.Dropdown(label: "White", value: Self.whiteTitle(photo.kelvin), choices: Self.whites.map { row in
                    .item(row.title, isOn: row.kelvin == photo.kelvin) { editorState.changePhoto { $0.kelvin = row.kelvin } }
                })
            }
            .panelReadout(Self.whiteTitle(photo.kelvin))
            .playtestField("White")
            SkyRow("Look") {
                VideoKit.Dropdown(label: "Look", value: photo.look.title, choices: LitPhoto.Look.allCases.map { look in
                    .item(look.title, isOn: look == photo.look) { editorState.changePhoto { $0.look = look } }
                })
            }
            .panelReadout(photo.look.title)
            .playtestField("Look")
        }
    }

    /// "+0.7", "-1", "+0".
    static func words(_ stops: Double) -> String {
        let tenths = (stops * 10).rounded() / 10
        return (tenths < 0 ? "-" : "+") + String(format: "%g", abs(tenths))
    }
}

/// A row of these sections: in a video, room for a key diamond before the
/// name, filled where the value can be keyed.
struct SkyRow<Control: View>: View {
    @Environment(EditorState.self) private var editorState
    let title: String
    var key: MotionProperty?
    @ViewBuilder let control: Control
    @State private var isHovering = false

    init(_ title: String, key: MotionProperty? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.key = key
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 4) {
            if editorState.documentHasTime {
                if let key { diamond(key) } else { Color.clear.frame(width: 18, height: 18) }
            }
            VideoKit.FieldRow(label: title) { control }
        }
        .frame(minHeight: 24)
    }

    private func diamond(_ key: MotionProperty) -> some View {
        let state = editorState.sceneLightKeyDiamond(key)
        let name = title.lowercased()
        let help = switch state {
        case .dormant: "Animate \(name) from here"
        case .betweenKeys: "Add a \(name) key here"
        case .onKey: "Remove this \(name) key"
        }
        return Button { editorState.toggleSceneLightKey(key) } label: {
            VideoKit.KeyDiamond(state: state == .dormant ? .dormant : state == .onKey ? .onKey : .armed, isHovering: isHovering)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .playtestHover("Key \(title)") { isHovering = $0 }
        .panelHelp(help)
        .accessibilityLabel(help)
        .playtestControl("Key", detail: title)
    }
}

/// The whole day, midnight to midnight, in its own light at that place and
/// date: drag along it and the day passes. Its menu jumps to the day's own
/// moments.
struct DayStrip: View {
    @Environment(EditorState.self) private var editorState
    let day: Daylight
    @State private var mark: History.Mark?
    @State private var held = false
    @State private var colours: (of: Daylight, stops: [Color])?

    /// What the strip's colours depend on: everything but the time.
    private var painted: Daylight {
        var d = day
        d.hour = 12
        d.north = 0
        return d
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: colours?.stops ?? [.gray, .gray], startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.16)))
                Capsule().fill(.white)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.45)))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .frame(width: 8, height: 20)
                    .offset(x: CGFloat(day.hour / 24) * max(geo.size.width - 8, 1))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !held {
                        held = true
                        mark = editorState.beginOneUndoStep()
                        editorState.dayInHand = true
                    }
                    let share = min(max((drag.location.x - 4) / max(geo.size.width - 8, 1), 0), 1)
                    // To the nearest five minutes: a day is no finer than that by hand.
                    editorState.setSceneLightValue(.lightHour, (Double(share) * 24 * 12).rounded() / 12)
                }
                .onEnded { _ in
                    held = false
                    editorState.endOneUndoStep(since: mark)
                    mark = nil
                    editorState.dayLetGo()
                })
        }
        .frame(height: 20)
        .contextMenu {
            ForEach(Daylight.Moment.allCases, id: \.self) { moment in
                if let hour = day.time(of: moment) {
                    Toggle(moment.title, isOn: Binding(get: { day.moment == moment },
                                                       set: { _ in editorState.setSceneLightValue(.lightHour, hour) }))
                }
            }
        }
        .task(id: painted) {
            let of = painted
            let made = await Task.detached(priority: .userInitiated) {
                of.strip().map { Color(.sRGB, red: $0.x, green: $0.y, blue: $0.z) }
            }.value
            if !Task.isCancelled { colours = (of, made) }
        }
        .accessibilityElement()
        .accessibilityLabel("Time of day")
        .accessibilityValue(day.timeWords)
        .accessibilityAdjustableAction { way in
            editorState.setSceneLightValue(.lightHour, min(max(day.hour + (way == .increment ? 0.25 : -0.25), 0), 24))
        }
        .playtestControl("Day Strip", detail: day.timeWords)
    }
}

/// The place, wearing its name, opening a find field over every city the app
/// knows. "47.61, -122.33" is a place too.
struct DaylightPlaceButton: View {
    @Environment(EditorState.self) private var editorState
    let place: DaylightPlace
    @State private var isOpen = false
    @State private var query = ""
    @FocusState private var finding: Bool

    private var found: [DaylightPlace] {
        if query.contains(","), let spot = DaylightPlace(named: query) { return [spot] }
        return DaylightPlace.search(query)
    }

    var body: some View {
        Button {
            query = ""
            isOpen.toggle()
        } label: {
            VideoKit.SelectFace(value: place.name, size: .small)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Place, \(place.name)")
        .panelReadout(place.name)
        .playtestControl("Place", detail: place.name)
        .popover(isPresented: $isOpen, arrowEdge: .leading) {
            VStack(spacing: 6) {
                TextField("City, or latitude, longitude", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($finding)
                    .onSubmit { if let first = found.first { choose(first) } }
                    .playtestField("Find a Place")
                ScrollViewReader { list in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(found, id: \.name) { city in
                                ModelerPopoverRow(title: city.name, on: city.name == place.name) { choose(city) }
                                    .playtestControl(city.name, detail: "Place")
                            }
                        }
                    }
                    .onAppear { list.scrollTo(place.name, anchor: .center) }
                }
                .frame(height: 220)
            }
            .padding(8)
            .frame(width: 230)
            .onAppear { finding = true }
        }
    }

    private func choose(_ city: DaylightPlace) {
        isOpen = false
        guard city != place else { return }
        editorState.changeDaylight { $0.place = city }
    }
}

// MARK: - What the rows do

extension EditorState {
    /// The day as the playhead has it; nil with no sun and sky.
    var daylightShown: Daylight? { document?.daylight(atDocumentTimeMS: documentTimeMS) }

    /// A day begun by hand: this Mac's own place and date, mid afternoon.
    static var dayAtHome: Daylight { .today(Date(), timeZone: .current) }

    /// Sun and Sky's switch. One undo step.
    func turnDaylight(on: Bool) {
        guard document?.hasDaylight != on else { return }
        perform { $0.setDaylight(on: on, day: Self.dayAtHome) }
    }

    /// The place, date, weather or north changed. One undo step.
    func changeDaylight(_ change: @escaping (inout Daylight) -> Void) {
        perform { $0.setDaylight(change) }
    }

    /// White or the look changed. One undo step.
    func changePhoto(_ change: @escaping (inout LitPhoto) -> Void) {
        perform { $0.setPhoto(change) }
    }

    /// Holds the exposure the camera has now, so a fading day is seen to
    /// fade, or lets it meter again.
    func holdExposure(_ on: Bool) {
        guard let document else { return }
        let read = document.placeLayers.lazy.compactMap { DocumentRenderer.placeReading(of: $0.id, in: document) }.first
        let stops = sceneLightValue(.lightExposure) ?? 0
        // The reading has the stops in it; the held value is without them.
        perform { $0.setPhoto { $0.ev = on ? ((read?.ev ?? 12) + stops) : nil } }
    }

    /// The strip was let go: the picture is drawn again at its own look.
    func dayLetGo() {
        dayInHand = false
        if let document { submit(document) }
    }

    /// Stands the picture's camera where the modelling view looks from,
    /// turning the sun and sky on for it. One undo step.
    func useModelerView() {
        guard let modeler, let id = modeler.layerID else { return }
        let camera = modeler.camera(of: modeler.activePane)
        perform { doc in
            if !doc.hasDaylight { doc.setDaylight(on: true, day: Self.dayAtHome) }
            doc.updateLayer(id: id) { $0.model?.placeCamera = camera }
        }
        modeler.refreshTitles()
        modeler.say("The picture is taken from here")
    }
}
