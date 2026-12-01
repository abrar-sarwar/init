import Charts
import Foundation
import InItCore
import InItDesignSystem
import Observation
import SwiftUI

@MainActor
@Observable
final class WeightTrackingViewModel {
    private let dependencies: AppDependencies
    private(set) var profile = HealthProfile()
    private(set) var measurements: [WeightMeasurement] = []
    private(set) var plans: [WeightPlan] = []
    private(set) var healthStatus: TrackingAuthorization?
    private(set) var message: String?
    var range: WeightChartRange = .weekly
    var amount = ""

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    private var user: UserID {
        dependencies.currentUserID
    }

    private var now: Date {
        dependencies.dateProvider.now()
    }

    var canUseHealth: Bool {
        dependencies.bodyMeasurements != nil
    }

    var points: [WeightChartPoint] {
        WeightHistory.points(measurements, range: range, calendar: dependencies.engine.calendar, now: now)
    }

    func load() async {
        profile = await dependencies.healthRecords.profile(for: user) ?? HealthProfile()
        measurements = await dependencies.healthRecords.measurements(for: user)
        plans = await dependencies.healthRecords.plans(for: user)
        healthStatus = await dependencies.bodyMeasurements?.authorization()
    }

    func add() async {
        guard let value = BodyUnits.parse(amount) else {
            message = "Enter a weight in \(profile.weightUnit.symbol)."
            return
        }
        let moment = now
        do {
            try await dependencies.healthRecords.save(WeightMeasurement(
                ownerID: user, kilograms: profile.weightUnit.kilograms(from: value),
                measuredAt: moment, provenance: .manual, createdAt: moment
            ), now: moment)
            amount = ""
            message = nil
            await HealthGoalSync(dependencies: dependencies).sync()
            await load()
        } catch {
            message = error.localizedDescription
        }
    }

    func delete(_ reading: WeightMeasurement) async {
        do {
            try await dependencies.healthRecords.deleteMeasurement(id: reading.id, owner: user)
            message = nil
            await HealthGoalSync(dependencies: dependencies).sync()
            await load()
        } catch {
            message = error.localizedDescription
        }
    }

    func toggleImport() async {
        if profile.importsBodyMeasurements == true {
            profile.importsBodyMeasurements = false
            await dependencies.healthRecords.setProfile(profile, for: user)
            message = "Automatic imports are off."
            return
        }
        guard let reader = dependencies.bodyMeasurements else { return }
        healthStatus = await reader.requestAuthorization()
        guard healthStatus?.mayHaveAccess == true else {
            message = "Apple Health readings are unavailable. You can still log weight here."
            return
        }
        profile.importsBodyMeasurements = true
        await dependencies.healthRecords.setProfile(profile, for: user)
        let added = await HealthGoalSync(dependencies: dependencies).importWeights(now: now)
        await HealthGoalSync(dependencies: dependencies).sync()
        await load()
        message = (added ?? 0) > 0 ? "New readings imported." : "No new readings were available."
    }
}

@MainActor
struct WeightTrackingView: View {
    @State private var viewModel: WeightTrackingViewModel
    @Environment(\.colors) private var colors

    init(dependencies: AppDependencies) {
        _viewModel = State(initialValue: WeightTrackingViewModel(dependencies: dependencies))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Label("Private on this device", systemImage: "lock")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                if let latest = viewModel.measurements.first {
                    Text(viewModel.profile.weightUnit.format(kilograms: latest.kilograms))
                        .font(Typography.title2)
                    Text("Latest reading").font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                Picker("Chart range", selection: $viewModel.range) {
                    ForEach(WeightChartRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if viewModel.points.isEmpty {
                    Text("There are no readings in this range.").foregroundStyle(colors.textSecondary)
                } else {
                    Chart(viewModel.points) { point in
                        let value = viewModel.profile.weightUnit.value(fromKilograms: point.kilograms)
                        LineMark(x: .value("Date", point.date), y: .value(viewModel.profile.weightUnit.symbol, value))
                        PointMark(x: .value("Date", point.date), y: .value(viewModel.profile.weightUnit.symbol, value))
                    }
                    .foregroundStyle(colors.accentStrong)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: Size.miloHero)
                    .accessibilityIdentifier("weight.chart")
                    Text(viewModel.range.caption).font(Typography.caption).foregroundStyle(colors.textSecondary)
                }
                ForEach(viewModel.plans) { plan in
                    Label("\(plan.direction.title) · \(plan.frequency.title) check-ins", systemImage: "calendar")
                        .font(Typography.subheadline)
                    if let target = plan.goalKilograms {
                        let unit = viewModel.profile.weightUnit
                        Text("Target \(unit.format(kilograms: target))")
                            .font(Typography.footnote).foregroundStyle(colors.textSecondary)
                    }
                }
                InItTextField("Weight (\(viewModel.profile.weightUnit.symbol))", text: $viewModel.amount, identifier: "weight.amount")
                    .decimalPad()
                Button("Log weight") { Task { await viewModel.add() } }
                    .buttonStyle(.inItPrimary)
                    .accessibilityIdentifier("weight.save")
                if viewModel.canUseHealth {
                    Button(viewModel.profile
                        .importsBodyMeasurements == true ? "Turn off Apple Health import" : "Import from Apple Health") {
                            Task { await viewModel.toggleImport() }
                        }
                        .buttonStyle(.inItSecondary)
                        .accessibilityIdentifier("weight.health")
                }
                if let message = viewModel.message {
                    NoticeBanner(message, kind: .info)
                }
                if !viewModel.measurements.isEmpty {
                    SectionHeader("Readings")
                    ForEach(viewModel.measurements) { reading in
                        HStack {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(viewModel.profile.weightUnit.format(kilograms: reading.kilograms))
                                    .font(Typography.bodyEmphasis)
                                Text("\(reading.measuredAt.formatted(date: .abbreviated, time: .omitted)) · \(reading.provenance.label)")
                                    .font(Typography.caption).foregroundStyle(colors.textSecondary)
                            }
                            Spacer()
                            Menu {
                                Button("Remove reading", role: .destructive) { Task { await viewModel.delete(reading) } }
                            } label: {
                                Image(systemName: "ellipsis").frame(minWidth: Size.minimumTouchTarget, minHeight: Size.minimumTouchTarget)
                            }
                            .accessibilityLabel("Reading options")
                        }
                    }
                }
            }
            .padding(Spacing.screenMargin)
            .padding(.bottom, Spacing.tabBarClearance)
        }
        .foregroundStyle(colors.textPrimary)
        .background(colors.background)
        .navigationTitle("Weight history")
        .inlineTitle()
        .keyboardDoneButton()
        .task { await viewModel.load() }
    }
}
