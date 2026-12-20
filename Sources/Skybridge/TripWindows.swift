import SwiftUI

/// Local, disposable sample data shared by the overview and the enlarged windows.
@Observable final class TripModel {
    var stops = ["Coffee by the Kamo River", "Walk the Philosopher’s Path", "Tea at a Gion machiya", "Dinner in Pontocho"]
    var completed: Set<Int> = [0]
    var expenses = [24000, 12600, 6400]
    var travelers = 2
}

struct TripWindow: View {
    let index: Int
    let model: TripModel

    private let ink = Color(red: 0.09, green: 0.18, blue: 0.18)
    private let jade = Color(red: 0.04, green: 0.44, blue: 0.36)
    private let amber = Color(red: 1, green: 0.78, blue: 0.4)
    private let mist = Color(red: 0.87, green: 0.96, blue: 0.92)

    var body: some View {
        GeometryReader { geo in
            let scale = max(0.1, min(geo.size.width / 460, geo.size.height / 240))
            Group {
                switch index {
                case 1: itinerary
                case 2: TimelineView(.periodic(from: .now, by: 1)) { tick in
                    railway(tick.date)
                }
                default: budget
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 17, weight: .medium))
            .frame(width: min(630, geo.size.width / scale) - 56, height: 206)
            .scaleEffect(scale)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(index == 1 ? Color(red: 1, green: 0.975, blue: 0.91) : index == 2 ? ink : mist)
        .environment(\.colorScheme, index == 2 ? .dark : .light)
        .foregroundStyle(index == 2 ? Color.white : ink)
        .clipped()
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .bold, design: .monospaced)).tracking(1.4)
    }

    private var itinerary: some View {
        @Bindable var trip = model
        return VStack(spacing: 0) {
            HStack {
                Text("A day in Kyoto").font(.system(size: 29, weight: .semibold, design: .serif))
                Spacer()
                caption("\(model.completed.count) / \(model.stops.count) DONE").foregroundStyle(jade)
            }
            .padding(.bottom, 10)
            ForEach(model.stops.indices, id: \.self) { i in
                let done = model.completed.contains(i)
                Divider().overlay(ink.opacity(0.1))
                HStack(spacing: 14) {
                    Button {
                        if done { model.completed.remove(i) } else { model.completed.insert(i) }
                    } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 21)).foregroundStyle(done ? jade : ink.opacity(0.45))
                    }
                    .accessibilityLabel(done ? "Mark pending" : "Mark complete")
                    TextField("Add a stop", text: $trip.stops[i]).textFieldStyle(.plain)
                        .strikethrough(done).opacity(done ? 0.55 : 1)
                    Text(["08:30", "10:00", "14:15", "19:00"][i])
                        .font(.system(size: 15, design: .monospaced)).foregroundStyle(ink.opacity(0.68))
                }.frame(maxHeight: .infinity)
            }
        }
    }

    private func railway(_ date: Date) -> some View {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let h = local.component(.hour, from: date)
        let m = local.component(.minute, from: date)
        let s = local.component(.second, from: date)
        let remaining = 600 - ((60 * m + s) % 600)
        return HStack(spacing: 26) {
            ZStack {
                Circle().fill(.white.opacity(0.05))
                ForEach(0..<60, id: \.self) { tick in
                    let major = tick % 5 == 0
                    Capsule().fill(.white.opacity(major ? 0.9 : 0.35))
                        .frame(width: major ? 3 : 1.5, height: major ? 12 : 5)
                        .offset(y: major ? -78 : -81)
                        .rotationEffect(.degrees(Double(tick) * 6))
                }
                hand(Double(h % 12) * 30 + Double(m) / 2, length: 42, width: 7, color: .white)
                hand(Double(m) * 6 + Double(s) / 10, length: 66, width: 5, color: .white)
                hand(Double(s) * 6, length: 74, width: 2, color: amber)
                Circle().fill(amber).frame(width: 11, height: 11)
            }.frame(width: 188, height: 188)
            VStack(alignment: .leading, spacing: 8) {
                caption("KYOTO  /  JST").foregroundStyle(amber)
                Text(String(format: "%02d:%02d", h, m))
                    .font(.system(size: 53, weight: .medium, design: .rounded)).monospacedDigit()
                Divider().overlay(.white.opacity(0.18)).padding(.vertical, 3)
                Label("Train to Osaka", systemImage: "tram.fill")
                Text(String(format: "In %02d:%02d · Demo", remaining / 60, remaining % 60))
                    .font(.system(size: 16, design: .monospaced)).foregroundStyle(amber)
            }
        }
    }

    private func hand(_ degrees: Double, length: CGFloat, width: CGFloat, color: Color) -> some View {
        Capsule().fill(color).frame(width: width, height: length)
            .offset(y: -length / 2).rotationEffect(.degrees(degrees))
    }

    private var budget: some View {
        let total = model.expenses.reduce(0, +)
        let colors = [jade, Color(red: 0.85, green: 0.43, blue: 0.25), Color.indigo]
        return VStack(spacing: 12) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    caption("TRIP TOTAL").foregroundStyle(jade)
                    Text("¥" + total.formatted()).font(.system(size: 34, weight: .bold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Stepper("\(model.travelers) travelers", value: Bindable(model).travelers, in: 2...8)
                        .fixedSize()
                    Text("¥" + (Double(total) / Double(model.travelers)).rounded().formatted() + " each")
                        .foregroundStyle(jade)
                }
            }
            GeometryReader { geo in
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        colors[i].frame(width: (geo.size.width - 6) * CGFloat(model.expenses[i]) / CGFloat(max(total, 1)))
                    }
                }
            }.frame(height: 13).clipShape(Capsule())
            ForEach(0..<3, id: \.self) { i in
                let category = ["Lodging", "Dining", "Transport"][i]
                HStack(spacing: 10) {
                    Circle().fill(colors[i]).frame(width: 10, height: 10)
                    Text(category)
                    Spacer()
                    Text("¥" + model.expenses[i].formatted()).monospacedDigit()
                    Stepper(category, value: Bindable(model).expenses[i], in: 0...99900, step: 100)
                        .labelsHidden()
                }
            }
        }
    }
}
