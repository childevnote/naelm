//
//  NaelmTests.swift
//  NaelmTests
//
//  핵심 로직 유닛 테스트

import Testing
import Foundation
import SwiftData
import CloudKit
@testable import Naelm

// MARK: - SM-2 Algorithm Tests

@MainActor
struct SM2AlgorithmTests {

    @Test func correctAnswerIncreasesInterval() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let result = SpacedRepetitionService.calculate(
            quality: 4,
            currentInterval: 1,
            currentRepetitions: 1,
            currentEaseFactor: 2.5,
            now: fixedNow
        )
        #expect(result.repetitions == 2)
        #expect(result.interval == 6)
        #expect(result.easeFactor >= 2.3)
        let expectedDate = Calendar.current.date(byAdding: .day, value: 6, to: fixedNow)!
        #expect(result.nextReviewDate == expectedDate)
    }

    @Test func incorrectAnswerResetsInterval() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let result = SpacedRepetitionService.calculate(
            quality: 1,
            currentInterval: 6,
            currentRepetitions: 3,
            currentEaseFactor: 2.5,
            now: fixedNow
        )
        #expect(result.repetitions == 0)
        #expect(result.interval == 0)
        #expect(result.nextReviewDate == fixedNow.addingTimeInterval(600))
    }

    @Test func perfectAnswerGivesHighEaseFactor() async throws {
        let result = SpacedRepetitionService.calculate(
            quality: 5,
            currentInterval: 1,
            currentRepetitions: 0,
            currentEaseFactor: 2.5
        )
        #expect(result.easeFactor >= 2.5)
        #expect(result.repetitions == 1)
    }

    @Test func easeFactorNeverBelowMinimum() async throws {
        let result = SpacedRepetitionService.calculate(
            quality: 3,
            currentInterval: 1,
            currentRepetitions: 0,
            currentEaseFactor: 1.3)
        #expect(result.easeFactor >= 1.3)
    }

    @Test func qualityIsClampedTo0And5() async throws {
        let low = SpacedRepetitionService.calculate(quality: -5, currentInterval: 1, currentRepetitions: 0, currentEaseFactor: 2.5)
        #expect(low.repetitions == 0)

        let high = SpacedRepetitionService.calculate(quality: 10, currentInterval: 1, currentRepetitions: 0, currentEaseFactor: 2.5)
        #expect(high.repetitions == 1)
    }

    @Test func fetchNewVocabularyWorksBeyond100StudiedWords() throws {
        let schema = Schema([
            Vocabulary.self,
            VocabularyMeaning.self,
            Grammar.self,
            LearningProgress.self,
            UserActivity.self,
            UserProfile.self,
            MonthlyScore.self,
            Friendship.self,
            BookmarkedWord.self,
        ])
        let config = ModelConfiguration(
            "test_vocab_beyond_100_\(UUID().uuidString)",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        var vocabs: [Vocabulary] = []
        for i in 1...130 {
            let v = Vocabulary(wordID: "w_\(i)", english: "word\(i)", korean: "뜻\(i)", frequencyLevel: (i <= 100 ? 1 : 2))
            context.insert(v)
            vocabs.append(v)
        }
        // 첫 100개 학습 완료 처리
        for i in 0..<100 {
            let p = LearningProgress(userID: "u1", itemType: "vocabulary", vocabulary: vocabs[i])
            p.isMastered = true
            context.insert(p)
        }
        try context.save()

        let nextWords = SpacedRepetitionService.fetchNewVocabulary(userID: "u1", limit: 10, context: context)
        #expect(nextWords.count == 10)
        #expect(nextWords.allSatisfy { $0.frequencyLevel == 2 })
    }
}

// MARK: - DashboardLaunchAction URL Tests

@MainActor
struct DashboardLaunchActionTests {

    @Test func vocabularyURL() {
        let url = URL(string: "naelm://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func grammarURL() {
        let url = URL(string: "naelm://study/grammar")!
        #expect(DashboardLaunchAction(url: url) == .startGrammar)
    }

    @Test func reviewURL() {
        let url = URL(string: "naelm://study/review")!
        #expect(DashboardLaunchAction(url: url) == .startReview)
    }

    @Test func unknownPathReturnsNil() {
        let url = URL(string: "naelm://study/unknown")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func wrongSchemeReturnsNil() {
        let url = URL(string: "https://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func schemeCaseInsensitive() {
        let url = URL(string: "NAELM://study/vocabulary")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func pathCaseInsensitive() {
        let url = URL(string: "naelm://study/VOCABULARY")!
        #expect(DashboardLaunchAction(url: url) == .startVocabulary)
    }

    @Test func hostCaseInsensitive() {
        let url = URL(string: "naelm://STUDY/grammar")!
        #expect(DashboardLaunchAction(url: url) == .startGrammar)
    }

    @Test func missingHostReturnsNil() {
        let url = URL(string: "naelm:///vocabulary")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }

    @Test func extraTrailingSlashReturnsNil() {
        let url = URL(string: "naelm://study/vocabulary/")!
        #expect(DashboardLaunchAction(url: url) == nil)
    }
}

// MARK: - TOEIC Score Range & Level Mapping Tests

@MainActor
struct TOEICScoreRangeTests {

    @Test func frequencyLevelsForTarget600() {
        let levels = TOEICScoreRange.frequencyLevels(forTarget: 600)
        #expect(levels == [1])
    }

    @Test func frequencyLevelsBelow600FallsBackToRange600() {
        #expect(TOEICScoreRange.rangesUpTo(target: 500) == [.range600])
    }

    @Test func frequencyLevelsForTarget900() {
        let levels = TOEICScoreRange.frequencyLevels(forTarget: 900)
        #expect(levels == [1, 2, 3, 4])
    }

    @Test func estimatedLevelMapsToValidFrequencyRange() {
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 0) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 1) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 2) == 1)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 3) == 2)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 4) == 3)
        #expect(CardViewModel.frequencyLevel(fromEstimatedLevel: 5) == 4)
    }
}

// MARK: - GamificationService Tests

@MainActor
struct GamificationServiceTests {

    @Test func level1WhenXPIsZero() {
        #expect(GamificationService.level(fromTotalXP: 0) == 1)
    }

    @Test func level1BeforeFirstThreshold() {
        #expect(GamificationService.level(fromTotalXP: 99) == 1)
    }

    @Test func level2AtExactThreshold() {
        #expect(GamificationService.level(fromTotalXP: 100) == 2)
    }

    @Test func level3AtCorrectCumulativeXP() {
        #expect(GamificationService.level(fromTotalXP: 300) == 3)
    }

    @Test func level4AtCorrectCumulativeXP() {
        #expect(GamificationService.level(fromTotalXP: 600) == 4)
    }

    @Test func levelNeverBelowOne() {
        #expect(GamificationService.level(fromTotalXP: -100) >= 1)
    }

    @Test func progressZeroAtLevelStart() {
        #expect(GamificationService.levelProgress(fromTotalXP: 0) == 0.0)
    }

    @Test func progressNeverNegativeForNegativeXP() {
        #expect(GamificationService.levelProgress(fromTotalXP: -50) == 0.0)
    }

    @Test func progressHalfwayThroughLevel() {
        let p = GamificationService.levelProgress(fromTotalXP: 50)
        #expect(abs(p - 0.5) < 0.01)
    }

    @Test func progressDoesNotExceedOne() {
        #expect(GamificationService.levelProgress(fromTotalXP: 100_000) <= 1.0)
    }

    @Test func xpToNextLevelFromZero() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 0) == 100)
    }

    @Test func xpToNextLevelAtLevel2Start() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 100) == 200)
    }

    @Test func xpToNextLevelNeverNegative() {
        #expect(GamificationService.xpToNextLevel(fromTotalXP: 999_999) >= 0)
    }

    @Test func levelAndProgressConsistent() {
        for xp in stride(from: 0, to: 10_000, by: 50) {
            let p = GamificationService.levelProgress(fromTotalXP: xp)
            #expect(p >= 0.0 && p <= 1.0, "xp=\(xp): progress \(p) out of range")
        }
    }

    @Test func streakPersistsNextMorningBeforeTodayStudy() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!

        let map: [Date: Bool] = [
            yesterday: true,
            twoDaysAgo: true
        ]
        #expect(GamificationService.calculateStreak(goalMetByDay: map, now: today, calendar: calendar) == 2)
    }

    @Test func streakBreaksAfterMissedFullDay() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!
        let map: [Date: Bool] = [twoDaysAgo: true]
        #expect(GamificationService.calculateStreak(goalMetByDay: map, now: today, calendar: calendar) == 0)
    }

    @Test func applyScoreDeltaClampsToTargetScore() {
        let result = GamificationService.applyScoreDelta(currentScore: 695, delta: 15, targetScore: 700)
        #expect(result == 700)
        let floored = GamificationService.applyScoreDelta(currentScore: 5, delta: -10, targetScore: 700)
        #expect(floored == 0)
    }
}

// MARK: - Grammar Data & Blank Substitution Tests

@MainActor
struct GrammarQualityTests {

    @Test func blankSentenceUsesWordBoundaries() {
        let result = QuizViewModel.blankSentence("The meeting will be held in Seoul.", target: "in")
        #expect(result == "The meeting will be held ___ Seoul.")

        let meeting = QuizViewModel.blankSentence("The meeting ends in five minutes.", target: "in")
        #expect(!meeting.contains("meet___g"))
        #expect(meeting.contains("ends ___ five"))
    }

    @Test func allBundledGrammarEntriesBlankCleanlyAndHaveKoreanCategory() throws {
        let url = try #require(Bundle.main.url(forResource: "Grammar", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        #expect(items.count == 860)

        var unmappedCategories = Set<String>()
        var brokenBlanks: [String] = []
        for item in items {
            let gid = item["grammarID"] as? String ?? "?"
            let example = item["correctExample"] as? String ?? ""
            let target = item["blankTarget"] as? String ?? ""
            let category = item["category"] as? String ?? ""
            if QuizCategoryChartView.categoryKoreanNames[category] == nil {
                unmappedCategories.insert(category)
            }
            let blanked = QuizViewModel.blankSentence(example, target: target)
            if !blanked.contains("___") {
                brokenBlanks.append(gid)
            }
        }
        #expect(unmappedCategories.isEmpty, "Unmapped categories: \(unmappedCategories)")
        #expect(brokenBlanks.isEmpty, "Broken blanks: \(brokenBlanks)")
    }
}

// MARK: - FriendService & Backup Payload Tests

struct FriendAndBackupHelperTests {

    @Test func friendCodeNormalization() {
        #expect(FriendService.normalizedFriendCode("naelm-ab12cd34") == "NAELM-AB12CD34")
        #expect(FriendService.normalizedFriendCode("ab12-cd34") == "NAELM-AB12CD34")
        let generated = FriendService.friendCode(from: "user_12345")
        #expect(generated.hasPrefix("NAELM-"))
        #expect(generated.count == 14)
    }

    @Test func hashedPublicIDIsDeterministicAndHex64() {
        let a = FriendService.publicID(from: "apple_user_abc")
        let b = FriendService.publicID(from: "apple_user_abc")
        #expect(a == b)
        #expect(a.count == 64)
        // Idempotent when already hashed
        #expect(FriendService.publicID(from: a) == a)
    }

    @Test func profilePayloadBackwardCompatibilityAndNewFields() throws {
        // 구버전 JSON (estimatedScore, hasExplicitlySetNickname 없음)
        let legacyJSON = """
        {
          "targetScore": 800,
          "estimatedLevel": 3,
          "hasCompletedOnboarding": true,
          "hasCompletedPlacementTest": true,
          "dailyVocabGoal": 20,
          "dailyGrammarGoal": 10,
          "timerEnabled": true,
          "vocabTimerSeconds": 15,
          "grammarTimerSeconds": 15,
          "nickname": "테스터",
          "nicknameChangedAt": null,
          "isPublicProfileRegistered": true
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ProfilePayload.self, from: legacyJSON)
        #expect(decoded.targetScore == 800)
        #expect(decoded.estimatedScore == nil)
        #expect(decoded.hasExplicitlySetNickname == nil)
    }
}

// MARK: - FriendService Schema Fallback Tests

struct FriendServiceSchemaFallbackTests {

    private func makeSampleRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: "profile_test")
        let record = CKRecord(recordType: "UserPublicProfile", recordID: recordID)
        record["publicID"] = "abc123" as CKRecordValue
        record["nickname"] = "테스터" as CKRecordValue
        record["friendCode"] = "NAELM-AB12CD34" as CKRecordValue
        record["estimatedLevel"] = Int64(3) as CKRecordValue
        record["targetScore"] = Int64(850) as CKRecordValue
        record["contactHashes"] = ["hash1"] as CKRecordValue
        record["monthlyXP"] = Int64(120) as CKRecordValue
        record["monthlyXPMonth"] = "2026-12" as CKRecordValue
        record["totalXP"] = Int64(500) as CKRecordValue
        record["streak"] = Int64(5) as CKRecordValue
        record["weeklyXP"] = Int64(40) as CKRecordValue
        return record
    }

    @Test func stage1FallbackPreservesFriendCodeAndCoreFields() {
        let record = makeSampleRecord()
        FriendService.stripOptionalFieldsForSchemaFallback(record, includeFriendCode: false)

        #expect(record["estimatedLevel"] == nil)
        #expect(record["targetScore"] == nil)
        #expect(record["contactHashes"] == nil)
        #expect(record["monthlyXPMonth"] == nil)

        #expect(record["friendCode"] as? String == "NAELM-AB12CD34")
        #expect(record["publicID"] as? String == "abc123")
        #expect(record["nickname"] as? String == "테스터")
        #expect(record["monthlyXP"] as? Int64 == 120)
        #expect(record["totalXP"] as? Int64 == 500)
        #expect(record["streak"] as? Int64 == 5)
        #expect(record["weeklyXP"] as? Int64 == 40)
    }

    @Test func stage2FallbackClearsFriendCodeAndKeepsCoreFields() {
        let record = makeSampleRecord()
        FriendService.stripOptionalFieldsForSchemaFallback(record, includeFriendCode: true)

        #expect(record["estimatedLevel"] == nil)
        #expect(record["targetScore"] == nil)
        #expect(record["contactHashes"] == nil)
        #expect(record["monthlyXPMonth"] == nil)
        #expect(record["friendCode"] == nil)

        #expect(record["publicID"] as? String == "abc123")
        #expect(record["nickname"] as? String == "테스터")
        #expect(record["monthlyXP"] as? Int64 == 120)
        #expect(record["totalXP"] as? Int64 == 500)
    }
}
