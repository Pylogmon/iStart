import Foundation

nonisolated struct ApplicationCategory: Identifiable, Equatable, Sendable {
    static let otherID = "istart.other"

    let id: String
    let title: String
    let applications: [InstalledApplication]
}

nonisolated enum ApplicationCategoryBuilder {
    static func buildCategories(from applications: [InstalledApplication]) -> [ApplicationCategory] {
        var grouped: [String: [InstalledApplication]] = [:]
        grouped.reserveCapacity(16)

        for application in applications {
            let identifier = normalizedCategoryIdentifier(for: application.categoryIdentifier)
            grouped[identifier, default: []].append(application)
        }

        return grouped
            .map { identifier, apps in
                // Applications arrive pre-sorted by localizedStandardCompare from ApplicationScanner,
                // so preserve order when already sorted or sort defensively for arbitrary inputs.
                let sortedApps: [InstalledApplication]
                if isSortedByName(apps) {
                    sortedApps = apps
                } else {
                    sortedApps = apps.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                }
                return ApplicationCategory(
                    id: identifier,
                    title: categoryTitle(for: identifier),
                    applications: sortedApps
                )
            }
            .sorted { lhs, rhs in
                let titleComparison = lhs.title.localizedStandardCompare(rhs.title)
                if titleComparison != .orderedSame {
                    return titleComparison == .orderedAscending
                }
                return lhs.id < rhs.id
            }
    }

    private static func isSortedByName(_ apps: [InstalledApplication]) -> Bool {
        guard apps.count > 1 else { return true }
        for index in 1..<apps.count {
            if apps[index - 1].name.localizedStandardCompare(apps[index].name) == .orderedDescending {
                return false
            }
        }
        return true
    }

    static func normalizedCategoryIdentifier(for identifier: String?) -> String {
        guard let identifier, knownCategoryIdentifiers.contains(identifier) else {
            return ApplicationCategory.otherID
        }
        return identifier
    }

    static func categoryTitle(for identifier: String) -> String {
        switch identifier {
        case "public.app-category.business":
            return String(localized: "Business")
        case "public.app-category.developer-tools":
            return String(localized: "Developer Tools")
        case "public.app-category.education":
            return String(localized: "Education")
        case "public.app-category.entertainment":
            return String(localized: "Entertainment")
        case "public.app-category.finance":
            return String(localized: "Finance")
        case "public.app-category.games":
            return String(localized: "Games")
        case "public.app-category.graphics-design":
            return String(localized: "Graphics & Design")
        case "public.app-category.healthcare-fitness":
            return String(localized: "Health & Fitness")
        case "public.app-category.lifestyle":
            return String(localized: "Lifestyle")
        case "public.app-category.medical":
            return String(localized: "Medical")
        case "public.app-category.music":
            return String(localized: "Music")
        case "public.app-category.news":
            return String(localized: "News")
        case "public.app-category.photography":
            return String(localized: "Photography")
        case "public.app-category.productivity":
            return String(localized: "Productivity")
        case "public.app-category.reference":
            return String(localized: "Reference")
        case "public.app-category.social-networking":
            return String(localized: "Social Networking")
        case "public.app-category.sports":
            return String(localized: "Sports")
        case "public.app-category.travel":
            return String(localized: "Travel")
        case "public.app-category.utilities":
            return String(localized: "Utilities")
        case "public.app-category.video":
            return String(localized: "Video")
        default:
            return String(localized: "Other")
        }
    }

    private static let knownCategoryIdentifiers: Set<String> = [
        "public.app-category.business",
        "public.app-category.developer-tools",
        "public.app-category.education",
        "public.app-category.entertainment",
        "public.app-category.finance",
        "public.app-category.games",
        "public.app-category.graphics-design",
        "public.app-category.healthcare-fitness",
        "public.app-category.lifestyle",
        "public.app-category.medical",
        "public.app-category.music",
        "public.app-category.news",
        "public.app-category.photography",
        "public.app-category.productivity",
        "public.app-category.reference",
        "public.app-category.social-networking",
        "public.app-category.sports",
        "public.app-category.travel",
        "public.app-category.utilities",
        "public.app-category.video"
    ]
}
