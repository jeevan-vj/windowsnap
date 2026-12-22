import Foundation

package enum ClipboardHistorySectionItem {
    case header(String)
    case item(ClipboardHistoryItem)

    package var isSelectable: Bool {
        if case .item = self { return true }
        return false
    }
}

package struct ClipboardHistoryFilterModel {
    package static func filter(
        history: [ClipboardHistoryItem],
        searchText: String,
        activeTypeFilters: Set<ClipboardItemType>
    ) -> [ClipboardHistoryItem] {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [ClipboardHistoryItem]

        if trimmedSearch.isEmpty {
            result = history
        } else {
            let query = trimmedSearch.lowercased()
            let matched = history.filter { item in
                item.preview.lowercased().contains(query) ||
                item.content.lowercased().contains(query) ||
                item.type.displayName.lowercased().contains(query)
            }
            result = sortPinnedFirst(matched)
        }

        if !activeTypeFilters.isEmpty {
            result = result.filter { activeTypeFilters.contains($0.type) }
        }

        return result
    }

    package static func sortPinnedFirst(_ items: [ClipboardHistoryItem]) -> [ClipboardHistoryItem] {
        let pinned = items.filter(\.isPinned).sorted { $0.timestamp > $1.timestamp }
        let unpinned = items.filter { !$0.isPinned }.sorted { $0.timestamp > $1.timestamp }
        return pinned + unpinned
    }

    /// Time buckets for unpinned items, newest first.
    package enum TimeBucket: CaseIterable {
        case today
        case yesterday
        case thisWeek
        case earlier

        var title: String {
            switch self {
            case .today: return "Today"
            case .yesterday: return "Yesterday"
            case .thisWeek: return "This Week"
            case .earlier: return "Earlier"
            }
        }

        static func bucket(for date: Date, now: Date, calendar: Calendar) -> TimeBucket {
            if calendar.isDate(date, inSameDayAs: now) { return .today }
            if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
               calendar.isDate(date, inSameDayAs: yesterday) {
                return .yesterday
            }
            if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= weekAgo {
                return .thisWeek
            }
            return .earlier
        }
    }

    package static func buildDisplayItems(
        from filteredHistory: [ClipboardHistoryItem],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ClipboardHistorySectionItem] {
        let pinned = filteredHistory.filter(\.isPinned)
        let unpinned = filteredHistory.filter { !$0.isPinned }
        var items: [ClipboardHistorySectionItem] = []

        if !pinned.isEmpty {
            items.append(.header("Pinned"))
            items.append(contentsOf: pinned.map { .item($0) })
        }

        var grouped: [TimeBucket: [ClipboardHistoryItem]] = [:]
        for item in unpinned {
            let bucket = TimeBucket.bucket(for: item.timestamp, now: now, calendar: calendar)
            grouped[bucket, default: []].append(item)
        }
        for bucket in TimeBucket.allCases {
            guard let bucketItems = grouped[bucket], !bucketItems.isEmpty else { continue }
            items.append(.header(bucket.title))
            items.append(contentsOf: bucketItems.map { .item($0) })
        }

        return items
    }

    package static func firstSelectableRow(in displayItems: [ClipboardHistorySectionItem]) -> Int {
        for (index, item) in displayItems.enumerated() where item.isSelectable {
            return index
        }
        return 0
    }

    package static func nextSelectableRow(
        after row: Int,
        direction: Int,
        in displayItems: [ClipboardHistorySectionItem]
    ) -> Int? {
        var candidate = row + direction
        while candidate >= 0 && candidate < displayItems.count {
            if displayItems[candidate].isSelectable {
                return candidate
            }
            candidate += direction
        }
        return nil
    }

    package static func itemCountLabel(
        filteredCount: Int,
        totalCount: Int,
        isSearching: Bool,
        activeFilterNames: [String]
    ) -> String {
        guard isSearching else {
            return "\(totalCount) item\(totalCount == 1 ? "" : "s")"
        }

        let filterNames = activeFilterNames.sorted().joined(separator: ", ")
        if !filterNames.isEmpty {
            return "\(filteredCount) of \(totalCount) \u{2022} \(filterNames)"
        }
        return "\(filteredCount) of \(totalCount)"
    }

    package static func isFiltering(searchText: String, activeTypeFilters: Set<ClipboardItemType>) -> Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !activeTypeFilters.isEmpty
    }
}
