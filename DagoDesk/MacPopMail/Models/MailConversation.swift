import Foundation

/// One inbox (or folder) row representing a reply chain.
struct MailConversation: Identifiable, Hashable {
    /// Stable key for the thread (conversation id, root Message-ID, or subject+participants).
    var id: String
    /// Oldest → newest.
    var messages: [MailMessage]

    /// Newest message in the chain (`group` never emits empty `messages`).
    var latest: MailMessage { messages[messages.count - 1] }
    var count: Int { messages.count }
    var hasUnread: Bool { messages.contains { !$0.isRead } }
    var messageIDs: [UUID] { messages.map(\.id) }

    /// Collapse a folder’s messages into conversations (latest first).
    static func group(_ messages: [MailMessage]) -> [MailConversation] {
        guard !messages.isEmpty else { return [] }

        // Avoid Dictionary(uniqueKeysWithValues:) — duplicate message IDs in store
        // would trap. Last write wins if duplicates exist.
        var parent: [UUID: UUID] = [:]
        parent.reserveCapacity(messages.count)
        for message in messages {
            parent[message.id] = message.id
        }

        func find(_ id: UUID) -> UUID {
            var current = id
            var seen: Set<UUID> = []
            while let next = parent[current], next != current {
                if !seen.insert(current).inserted { break }
                current = next
            }
            var compress = id
            while let next = parent[compress], next != compress {
                parent[compress] = current
                compress = next
            }
            return current
        }

        func union(_ a: UUID, _ b: UUID) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        // 1) Microsoft Graph conversationId
        var byConversation: [String: UUID] = [:]
        for message in messages {
            let cid = message.conversationId
            guard !cid.isEmpty else { continue }
            if let existing = byConversation[cid] {
                union(existing, message.id)
            } else {
                byConversation[cid] = message.id
            }
        }

        // 2) RFC Message-ID / In-Reply-To / References
        var byRFC: [String: UUID] = [:]
        for message in messages {
            if !message.rfcMessageID.isEmpty {
                if let existing = byRFC[message.rfcMessageID] {
                    union(existing, message.id)
                } else {
                    byRFC[message.rfcMessageID] = message.id
                }
            }
        }
        for message in messages {
            for ref in message.referencedMessageIDs {
                if let existing = byRFC[ref] {
                    union(existing, message.id)
                }
            }
        }

        // 3) Fallback: same folder + normalized subject + overlapping participants.
        // Use an email→message index (O(n·p)) — pairwise O(n²) hung launch on large mailboxes.
        var subjectBuckets: [String: [MailMessage]] = [:]
        for message in messages {
            let subject = message.normalizedThreadSubject
            guard !subject.isEmpty else { continue }
            let key = "\(message.folder.id)|\(subject)"
            subjectBuckets[key, default: []].append(message)
        }
        for bucket in subjectBuckets.values where bucket.count > 1 {
            var byEmail: [String: UUID] = [:]
            for message in bucket {
                for email in message.participantEmails {
                    if let existing = byEmail[email] {
                        union(existing, message.id)
                    } else {
                        byEmail[email] = message.id
                    }
                }
            }
        }

        var grouped: [UUID: [MailMessage]] = [:]
        for message in messages {
            grouped[find(message.id), default: []].append(message)
        }

        return grouped.values.compactMap { members -> MailConversation? in
            guard !members.isEmpty else { return nil }
            let sorted = members.sorted { $0.date < $1.date }
            let finalKey: String
            if let cid = sorted.first(where: { !$0.conversationId.isEmpty })?.conversationId {
                finalKey = "graph:\(cid)"
            } else if let mid = sorted.first(where: { !$0.rfcMessageID.isEmpty })?.rfcMessageID {
                finalKey = "rfc:\(mid)"
            } else {
                finalKey = "local:\(sorted.map(\.id.uuidString).sorted().joined(separator: "-"))"
            }
            return MailConversation(id: finalKey, messages: sorted)
        }
        .sorted { $0.latest.date > $1.latest.date }
    }
}
