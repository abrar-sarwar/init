import Foundation
import InItCore
import InItDesignSystem
import SwiftUI

struct WeightSetupDraft {
    var ageBand: AgeBand?
    var weightUnit = BodyUnits.defaults(for: .current).weight
    var heightUnit = BodyUnits.defaults(for: .current).height
    var current = ""
    var target = ""
    var band = ""
    var height = ""
    var feet = ""
    var inches = ""
    var frequency: CheckInFrequency = .weekly

    var mode: WeightPlan.Mode {
        WeightPlanRules.mode(for: ageBand)
    }

    var currentKilograms: Double? {
        kilograms(current)
    }

    var targetKilograms: Double? {
        mode == .weightTarget ? kilograms(target) : nil
    }

    var bandKilograms: Double? {
        mode == .weightTarget ? kilograms(band) : nil
    }

    var centimeters: Double? {
        switch heightUnit {
        case .centimeters: BodyUnits.parse(height)
        case .feetAndInches:
            if let feet = Int(feet), (0 ... 9).contains(feet),
               let inches = BodyUnits.parse(inches.isEmpty ? "0" : inches), (0 ..< 12).contains(inches) {
                BodyUnits.centimeters(feet: feet, inches: inches)
            } else {
                nil
            }
        }
    }

    private func kilograms(_ text: String) -> Double? {
        BodyUnits.parse(text).map(weightUnit.kilograms(from:))
    }

    func issue(for direction: WeightDirection) -> String? {
        if !current.isEmpty, currentKilograms == nil {
            return WeightPlanIssue.implausibleWeight.errorDescription
        }
        if mode == .weightTarget, !target.isEmpty, targetKilograms == nil {
            return WeightPlanIssue.implausibleWeight.errorDescription
        }
        let hasHeight = heightUnit == .centimeters ? !height.isEmpty : !feet.isEmpty || !inches.isEmpty
        if hasHeight, centimeters == nil {
            return WeightPlanIssue.implausibleHeight.errorDescription
        }
        if direction == .maintain, mode == .weightTarget, !band.isEmpty, !(bandKilograms.map { $0 > 0 && $0 <= 10 } ?? false) {
            return "Enter a positive maintenance range of up to \(weightUnit.format(kilograms: 10))."
        }
        return WeightPlanRules.issues(
            direction: direction, mode: mode, currentKilograms: currentKilograms,
            goalKilograms: targetKilograms, heightCentimeters: centimeters
        ).first?.errorDescription
    }
}

struct WeightSetupFields: View {
    let direction: WeightDirection
    @Binding var draft: WeightSetupDraft
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Private weight plan")
            Picker("Age group", selection: $draft.ageBand) {
                Text("Prefer not to say").tag(AgeBand?.none)
                Text("18 or older").tag(Optional(AgeBand.adult))
                Text("Under 18").tag(Optional(AgeBand.minor))
            }
            Picker("Weight unit", selection: $draft.weightUnit) {
                ForEach(WeightUnit.allCases) { Text($0.title).tag($0) }
            }
            InItTextField("Current weight (\(draft.weightUnit.symbol))", text: $draft.current, identifier: "goal.weight.current")
                .decimalPad()
            if draft.mode == .weightTarget {
                InItTextField("Target weight (\(draft.weightUnit.symbol))", text: $draft.target, identifier: "goal.weight.target")
                    .decimalPad()
                if direction == .maintain {
                    InItTextField("Optional range ± (\(draft.weightUnit.symbol))", text: $draft.band, identifier: "goal.weight.range")
                        .decimalPad()
                }
            } else {
                Text("Choose a check-in rhythm and focus on habits that support you.")
                    .font(Typography.footnote).foregroundStyle(colors.textSecondary)
            }
            Picker("Height unit", selection: $draft.heightUnit) {
                ForEach(HeightUnit.allCases) { Text($0.title).tag($0) }
            }
            if draft.heightUnit == .centimeters {
                InItTextField("Height (cm, optional)", text: $draft.height, identifier: "goal.weight.height")
                    .decimalPad()
            } else {
                HStack(spacing: Spacing.sm) {
                    InItTextField("Feet (optional)", text: $draft.feet, identifier: "goal.weight.feet").numberPad()
                    InItTextField("Inches", text: $draft.inches, identifier: "goal.weight.inches").numberPad()
                }
            }
            Picker("Check-in preference", selection: $draft.frequency) {
                ForEach(CheckInFrequency.allCases.filter { $0 != .daily }) { Text($0.title).tag($0) }
            }
            Text("Measurements stay on this device.")
                .font(Typography.footnote).foregroundStyle(colors.textSecondary)
        }
        .onChange(of: draft.weightUnit) { previous, next in
            draft.current = convertedWeight(draft.current, from: previous, to: next)
            draft.target = convertedWeight(draft.target, from: previous, to: next)
            draft.band = convertedWeight(draft.band, from: previous, to: next)
        }
        .onChange(of: draft.heightUnit) { previous, _ in
            if previous == .centimeters, let centimeters = BodyUnits.parse(draft.height),
               WeightPlanRules.plausibleCentimeters.contains(centimeters) {
                let height = BodyUnits.feetInches(fromCentimeters: centimeters)
                draft.feet = String(height.feet)
                draft.inches = String(height.inches)
            } else if previous == .feetAndInches, let feet = Int(draft.feet),
                      (0 ... 9).contains(feet), let inches = BodyUnits.parse(draft.inches), (0 ..< 12).contains(inches) {
                draft.height = BodyUnits.centimeters(feet: feet, inches: inches).formatted(.number.precision(.fractionLength(0 ... 1)))
            }
        }
        .accessibilityIdentifier("goal.weight.setup")
    }

    private func convertedWeight(_ text: String, from previous: WeightUnit, to next: WeightUnit) -> String {
        guard let value = BodyUnits.parse(text) else { return text }
        return next.number(kilograms: previous.kilograms(from: value), fractionDigits: 2)
    }
}

extension View {
    func decimalPad() -> some View {
        #if os(iOS)
            keyboardType(.decimalPad)
        #else
            self
        #endif
    }
}
