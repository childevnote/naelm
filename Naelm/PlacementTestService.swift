//
//  PlacementTestService.swift
//  Naelm
//
//  온보딩 배치 테스트 및 주 1회 실력 재측정 테스트의 순수 로직 서비스.
//

import Foundation

enum PlacementTestService {

    /// 재측정 테스트 쿨다운 기간 (일)
    static let retestCooldownDays: Int = 7

    /// 마지막 테스트 완료 시각 기준 재측정 가능 여부를 반환합니다.
    nonisolated static func canTakeRetest(lastTestAt: Date?, now: Date = Date()) -> Bool {
        guard let lastTestAt else { return true }
        guard let nextDate = nextAvailableDate(lastTestAt: lastTestAt) else { return true }
        return now >= nextDate
    }

    /// 다음 재측정 가능 시각을 반환합니다.
    nonisolated static func nextAvailableDate(lastTestAt: Date?) -> Date? {
        guard let lastTestAt else { return nil }
        return Calendar.current.date(byAdding: .day, value: retestCooldownDays, to: lastTestAt)
    }

    /// 다음 재측정까지 남은 일수(올림, 0 이상)를 반환합니다.
    nonisolated static func daysUntilNextRetest(lastTestAt: Date?, now: Date = Date()) -> Int {
        guard let nextDate = nextAvailableDate(lastTestAt: lastTestAt), now < nextDate else {
            return 0
        }
        let seconds = nextDate.timeIntervalSince(now)
        return max(1, Int(ceil(seconds / 86_400)))
    }

    /// 구간별 정답 수 기반 대칭 수준 판정 알고리즘 (Pure Function).
    /// - 600: s600 >= 3 → Lv 2
    /// - 700: s700 >= 3 && s600 >= 2 → Lv 3
    /// - 800: s800 >= 3 && s700 >= 2 && s600 >= 2 → Lv 4
    /// - 900: s900 >= 3 && s800 >= 2 && s700 >= 2 → Lv 5
    /// - 전체 정답 < 4 → Lv 1
    nonisolated static func calculateLevel(answers: [(level: Int, correct: Bool)]) -> Int {
        var scoreByLevel: [Int: Int] = [1: 0, 2: 0, 3: 0, 4: 0]
        for answer in answers where answer.correct {
            scoreByLevel[answer.level, default: 0] += 1
        }

        let s600 = scoreByLevel[1] ?? 0
        let s700 = scoreByLevel[2] ?? 0
        let s800 = scoreByLevel[3] ?? 0
        let s900 = scoreByLevel[4] ?? 0
        let totalCorrect = s600 + s700 + s800 + s900

        if totalCorrect < 4 { return 1 }

        if s900 >= 3 && s800 >= 2 && s700 >= 2 { return 5 }
        if s800 >= 3 && s700 >= 2 && s600 >= 2 { return 4 }
        if s700 >= 3 && s600 >= 2 { return 3 }
        if s600 >= 3 { return 2 }
        return 1
    }

    /// 난이도 1~4별 단어 3개 + 문법 2개 = 총 20문항 배치/재측정 테스트 세트를 생성합니다.
    static func generateQuestions(
        vocabList: [Vocabulary],
        grammarList: [Grammar]
    ) -> [PlacementQuestion] {
        var questions: [PlacementQuestion] = []
        var usedEnglish = Set<String>()
        var usedGrammarIDs = Set<String>()

        for level in [1, 2, 3, 4] {
            // 1) 어휘 3문항
            let levelVocabs = vocabList.filter { $0.frequencyLevel == level }.shuffled()
            var pickedVocabs: [Vocabulary] = []
            for v in levelVocabs where !usedEnglish.contains(v.english.lowercased()) {
                pickedVocabs.append(v)
                usedEnglish.insert(v.english.lowercased())
                if pickedVocabs.count == 3 { break }
            }

            for vocab in pickedVocabs {
                let samePosPool = vocabList.filter {
                    $0.wordID != vocab.wordID &&
                    $0.partOfSpeech == vocab.partOfSpeech &&
                    $0.korean != vocab.korean
                }.shuffled()
                let otherPool = vocabList.filter {
                    $0.wordID != vocab.wordID &&
                    $0.korean != vocab.korean
                }.shuffled()

                var seenOptions = Set<String>([vocab.korean])
                var distractors: [String] = []
                for candidate in samePosPool + otherPool {
                    guard distractors.count < 3 else { break }
                    if seenOptions.insert(candidate.korean).inserted {
                        distractors.append(candidate.korean)
                    }
                }
                guard distractors.count == 3 else { continue }

                var options = [vocab.korean] + distractors
                options.shuffle()

                questions.append(
                    PlacementQuestion(
                        type: .vocabulary,
                        question: "'\(vocab.english)'의 뜻은?",
                        options: options,
                        correctAnswer: vocab.korean,
                        difficulty: level
                    )
                )
            }

            // 2) 문법 2문항
            let levelGrammars = grammarList.filter {
                $0.difficultyLevel == level &&
                !$0.correctExample.isEmpty &&
                !$0.blankTarget.isEmpty &&
                !usedGrammarIDs.contains($0.grammarID)
            }.shuffled()

            var pickedGrammars: [Grammar] = []
            for g in levelGrammars {
                let blanked = QuizViewModel.blankSentence(g.correctExample, target: g.blankTarget)
                guard blanked != g.correctExample else { continue }
                pickedGrammars.append(g)
                usedGrammarIDs.insert(g.grammarID)
                if pickedGrammars.count == 2 { break }
            }

            for grammar in pickedGrammars {
                let blanked = QuizViewModel.blankSentence(grammar.correctExample, target: grammar.blankTarget)
                var seenOptions = Set<String>([grammar.blankTarget.lowercased()])
                var distractors: [String] = []

                for raw in grammar.distractors.components(separatedBy: ",") {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && seenOptions.insert(trimmed.lowercased()).inserted {
                        distractors.append(trimmed)
                    }
                }
                for fallback in ["however", "therefore", "although", "moreover", "consequently", "nevertheless"].shuffled() {
                    guard distractors.count < 3 else { break }
                    if seenOptions.insert(fallback.lowercased()).inserted {
                        distractors.append(fallback)
                    }
                }
                guard distractors.count >= 3 else { continue }

                var options = [grammar.blankTarget] + Array(distractors.prefix(3))
                options.shuffle()

                questions.append(
                    PlacementQuestion(
                        type: .grammar,
                        question: blanked,
                        options: options,
                        correctAnswer: grammar.blankTarget,
                        difficulty: level
                    )
                )
            }
        }

        return questions
    }
}
