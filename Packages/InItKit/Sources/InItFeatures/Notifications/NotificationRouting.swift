import InItCore
import InItDesignSystem
import SwiftUI

/// What a notification opens over the current tab. Opening over the tab (instead of resetting its navigation) keeps
/// where the person was: closing the sheet puts them back exactly there.
enum RoutedSheet: Identifiable, Hashable {
    case circle(InItCore.Circle)
    case goal(Goal)
    case friends
    case messages
    case notifications
    case achievements
    case notificationSettings

    var id: String {
        switch self {
        case let .circle(circle): "circle|\(circle.id)"
        case let .goal(goal): "goal|\(goal.id)"
        case .friends: "friends"
        case .messages: "messages"
        case .notifications: "notifications"
        case .achievements: "achievements"
        case .notificationSettings: "notificationSettings"
        }
    }
}

/// Where a destination lands: a tab, a sheet over the current tab, or nothing when the content is gone or isn't the
/// person's to see.
enum NotificationRoute: Equatable {
    case tab(AppTab)
    case sheet(RoutedSheet)
    case none

    static func resolve(_ destination: NotificationDestination, dependencies: AppDependencies) async -> NotificationRoute {
        let me = dependencies.currentUserID
        switch destination {
        case .today, .focus: return .tab(.today)
        case .milo: return .tab(.milo)
        case .commitment: return .tab(.circles)
        case .friends: return .sheet(.friends)
        case .messages: return .sheet(.messages)
        case .notifications: return .sheet(.notifications)
        case .achievements: return .sheet(.achievements)
        case .notificationSettings: return .sheet(.notificationSettings)
        case let .goal(id):
            // Only the person's own goal; a link to anyone else's opens nothing.
            guard let goal = try? await dependencies.goals.goal(id: id), goal.ownerID == me else { return .tab(.today) }
            return .sheet(.goal(goal))
        case let .circle(id):
            let mine = await (try? dependencies.circles.circles(containing: me)) ?? []
            guard let circle = mine.first(where: { $0.id == id }) else { return .tab(.circles) }
            return .sheet(.circle(circle))
        }
    }
}

struct RoutedSheetView: View {
    let sheet: RoutedSheet
    let dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch sheet {
        case .notifications:
            NotificationsView(viewModel: NotificationsViewModel(dependencies: dependencies), dependencies: dependencies)
        case .messages:
            MessagesView(dependencies: dependencies)
        case .notificationSettings:
            NavigationStack { NotificationSettingsView(dependencies: dependencies).toolbar { done } }
        case let .circle(circle):
            NavigationStack { CircleDetailView(circle: circle, dependencies: dependencies).toolbar { done } }
        case let .goal(goal):
            NavigationStack { GoalDetailView(goal: goal, dependencies: dependencies).toolbar { done } }
        case .friends:
            NavigationStack { FriendsView(dependencies: dependencies).toolbar { done } }
        case .achievements:
            NavigationStack { AchievementsView(viewModel: AchievementsViewModel(dependencies: dependencies)).toolbar { done } }
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }.accessibilityIdentifier("routed.done")
        }
    }
}
