import Foundation
import SwiftData

@MainActor
final class GuestDataMigrationService {
    static let shared = GuestDataMigrationService()

    private init() {}

    func migrateIfNeeded(from oldUserID: String, to newUserID: String, context: ModelContext) {
        guard oldUserID.hasPrefix("guest_"),
              !newUserID.hasPrefix("guest_"),
              oldUserID != newUserID else { return }

        migrateUserProfile(from: oldUserID, to: newUserID, context: context)
        migrateUserField(LearningProgress.self, from: oldUserID, to: newUserID, context: context)
        migrateUserField(UserActivity.self, from: oldUserID, to: newUserID, context: context)
        migrateUserField(MonthlyScore.self, from: oldUserID, to: newUserID, context: context)
        migrateUserField(BookmarkedWord.self, from: oldUserID, to: newUserID, context: context)
        migrateFriendships(from: oldUserID, to: newUserID, context: context)

        try? context.save()
    }

    private func migrateUserProfile(from oldUserID: String, to newUserID: String, context: ModelContext) {
        let oldPredicate = #Predicate<UserProfile> { $0.userID == oldUserID }
        let oldDescriptor = FetchDescriptor<UserProfile>(predicate: oldPredicate)
        guard let oldProfile = try? context.fetch(oldDescriptor).first else { return }

        let newPredicate = #Predicate<UserProfile> { $0.userID == newUserID }
        let newDescriptor = FetchDescriptor<UserProfile>(predicate: newPredicate)

        if let newProfile = try? context.fetch(newDescriptor).first {
            if newProfile.nickname.isEmpty { newProfile.nickname = oldProfile.nickname }
            newProfile.targetScore = max(newProfile.targetScore, oldProfile.targetScore)
            newProfile.estimatedScore = max(newProfile.estimatedScore, oldProfile.estimatedScore)
            newProfile.estimatedLevel = GamificationService.estimatedLevel(fromScore: newProfile.estimatedScore)
            newProfile.hasCompletedOnboarding = newProfile.hasCompletedOnboarding || oldProfile.hasCompletedOnboarding
            newProfile.hasCompletedPlacementTest = newProfile.hasCompletedPlacementTest || oldProfile.hasCompletedPlacementTest
            if let oldTest = oldProfile.lastPlacementTestAt,
               let newTest = newProfile.lastPlacementTestAt {
                newProfile.lastPlacementTestAt = max(oldTest, newTest)
            } else {
                newProfile.lastPlacementTestAt = newProfile.lastPlacementTestAt ?? oldProfile.lastPlacementTestAt
            }
            newProfile.dailyVocabGoal = oldProfile.dailyVocabGoal
            newProfile.dailyGrammarGoal = oldProfile.dailyGrammarGoal
            newProfile.timerEnabled = oldProfile.timerEnabled
            newProfile.vocabTimerSeconds = oldProfile.vocabTimerSeconds
            newProfile.grammarTimerSeconds = oldProfile.grammarTimerSeconds
            newProfile.nicknameChangedAt = newProfile.nicknameChangedAt ?? oldProfile.nicknameChangedAt
            newProfile.isPublicProfileRegistered = newProfile.isPublicProfileRegistered || oldProfile.isPublicProfileRegistered
            newProfile.hasExplicitlySetNickname = newProfile.hasExplicitlySetNickname || oldProfile.hasExplicitlySetNickname
            context.delete(oldProfile)
            return
        }

        oldProfile.userID = newUserID
    }

    private func migrateFriendships(from oldUserID: String, to newUserID: String, context: ModelContext) {
        let oldItems = (try? context.fetch(FetchDescriptor<Friendship>(predicate: #Predicate { $0.userID == oldUserID }))) ?? []
        let newItems = (try? context.fetch(FetchDescriptor<Friendship>(predicate: #Predicate { $0.userID == newUserID }))) ?? []
        var existingIDs = Set(newItems.map(\.friendID))

        for friendship in oldItems {
            if existingIDs.contains(friendship.friendID) {
                context.delete(friendship)
            } else {
                friendship.userID = newUserID
                existingIDs.insert(friendship.friendID)
            }
        }
    }

    private func migrateUserField<T: PersistentModel>(
        _ type: T.Type,
        from oldUserID: String,
        to newUserID: String,
        context: ModelContext
    ) {
        let calendar = Calendar.current
        switch type {
        case is LearningProgress.Type:
            let oldItems = (try? context.fetch(FetchDescriptor<LearningProgress>(predicate: #Predicate { $0.userID == oldUserID }))) ?? []
            let newItems = (try? context.fetch(FetchDescriptor<LearningProgress>(predicate: #Predicate { $0.userID == newUserID }))) ?? []
            var existingKeys = Set(newItems.compactMap { progress -> String? in
                if let wid = progress.vocabulary?.wordID { return "v:\(wid)" }
                if let gid = progress.grammar?.grammarID { return "g:\(gid)" }
                return nil
            })
            for item in oldItems {
                let key: String? = item.vocabulary.map { "v:\($0.wordID)" } ?? item.grammar.map { "g:\($0.grammarID)" }
                if let key, existingKeys.contains(key) {
                    context.delete(item)
                } else {
                    item.userID = newUserID
                    if let key { existingKeys.insert(key) }
                }
            }

        case is UserActivity.Type:
            let oldItems = (try? context.fetch(FetchDescriptor<UserActivity>(predicate: #Predicate { $0.userID == oldUserID }))) ?? []
            let newItems = (try? context.fetch(FetchDescriptor<UserActivity>(predicate: #Predicate { $0.userID == newUserID }))) ?? []
            var newByDay = Dictionary(newItems.map { (calendar.startOfDay(for: $0.activityDate), $0) }, uniquingKeysWith: { first, _ in first })
            for item in oldItems {
                let day = calendar.startOfDay(for: item.activityDate)
                if let existing = newByDay[day] {
                    existing.wordsStudied += item.wordsStudied
                    existing.grammarStudied += item.grammarStudied
                    existing.studyDurationSeconds += item.studyDurationSeconds
                    existing.quizTotal += item.quizTotal
                    existing.quizCorrect += item.quizCorrect
                    existing.quizAccuracy = existing.quizTotal > 0 ? Double(existing.quizCorrect) / Double(existing.quizTotal) : 0
                    existing.dailyGoalMet = existing.dailyGoalMet || item.dailyGoalMet
                    existing.xpEarned += item.xpEarned
                    context.delete(item)
                } else {
                    item.userID = newUserID
                    newByDay[day] = item
                }
            }

        case is MonthlyScore.Type:
            let oldItems = (try? context.fetch(FetchDescriptor<MonthlyScore>(predicate: #Predicate { $0.userID == oldUserID }))) ?? []
            let newItems = (try? context.fetch(FetchDescriptor<MonthlyScore>(predicate: #Predicate { $0.userID == newUserID }))) ?? []
            var newByMonth = Dictionary(newItems.map { ($0.month, $0) }, uniquingKeysWith: { first, _ in first })
            for item in oldItems {
                if let existing = newByMonth[item.month] {
                    existing.score += item.score
                    existing.achievementRate = max(existing.achievementRate, item.achievementRate)
                    context.delete(item)
                } else {
                    item.userID = newUserID
                    newByMonth[item.month] = item
                }
            }

        case is BookmarkedWord.Type:
            let oldItems = (try? context.fetch(FetchDescriptor<BookmarkedWord>(predicate: #Predicate { $0.userID == oldUserID }))) ?? []
            let newItems = (try? context.fetch(FetchDescriptor<BookmarkedWord>(predicate: #Predicate { $0.userID == newUserID }))) ?? []
            var existingIDs = Set(newItems.map(\.wordID))
            for item in oldItems {
                if existingIDs.contains(item.wordID) {
                    context.delete(item)
                } else {
                    item.userID = newUserID
                    existingIDs.insert(item.wordID)
                }
            }

        default:
            break
        }
    }
}
