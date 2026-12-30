//
//  DataLoader.swift
//  Naelm
//
//  Created by 김동진 on 4/3/26.
//
//  번들 JSON에서 정적 학습 데이터를 SwiftData에 시딩하는 유틸리티.
//  ──────────────────────────────────────────────
//  설계 원칙:
//    1. 멱등성(Idempotent) — 앱을 여러 번 실행해도 중복 삽입 없음
//    2. @MainActor — SwiftData ModelContext는 메인 액터에서 접근
//    3. dataVersion 필드로 향후 시드 데이터 업데이트 지원
//  ──────────────────────────────────────────────

import Foundation
import SwiftData
import os

// MARK: - JSON 디코딩용 DTO (Data Transfer Object)

private struct VocabularyMeaningDTO: Decodable {
    let meaningID: String
    let pos: String?
    let korean: String?
    let exampleSentence: String?
    let exampleTranslation: String?
    let synonyms: String?
    let order: Int?
}

private struct VocabularyDTO: Decodable {
    let wordID: String
    let english: String
    let pronunciation: String?
    let frequencyLevel: Int?
    let category: String?
    let dataVersion: Int?

    // ── 단일 의미 단어용 플랫 필드 ──
    let korean: String?
    let partOfSpeech: String?
    let exampleSentence: String?
    let exampleTranslation: String?
    let synonyms: String?

    // ── 다중 의미 단어용 계층 필드 ──
    let meanings: [VocabularyMeaningDTO]?
}

private struct GrammarDTO: Decodable {
    let grammarID: String
    let title: String
    let explanation: String
    let toeicPart: String?
    let difficultyLevel: Int?
    let correctExample: String?
    let incorrectExample: String?
    let tip: String?
    let category: String?
    let blankTarget: String?
    let distractors: String?
    let quizType: String?
    let dataVersion: Int?
}

// MARK: - DataLoader

@MainActor
final class DataLoader {

    /// 번들 시드 데이터의 최신 스키마 버전 (Grammar.json / Vocabulary.json 수정 시 함께 상향)
    static let currentSeedVersion = 8
    private static let seedVersionKey = "naelm.seed.dataVersion"

    // MARK: - Public API

    /// 모든 시드 데이터를 로드합니다. 성공 여부를 반환합니다.
    @discardableResult
    static func seedAllIfNeeded(context: ModelContext, forceCheck: Bool = false) -> Bool {
        if !forceCheck,
           UserDefaults.standard.integer(forKey: seedVersionKey) >= currentSeedVersion,
           let vocabCount = try? context.fetchCount(FetchDescriptor<Vocabulary>()),
           let grammarCount = try? context.fetchCount(FetchDescriptor<Grammar>()),
           vocabCount > 0, grammarCount > 0 {
            AppLogger.data.debug("Seed data already at version \(currentSeedVersion) — skipping JSON decode")
            return true
        }

        let vocabOK = seedVocabularyIfNeeded(context: context)
        let grammarOK = seedGrammarIfNeeded(context: context)
        guard vocabOK && grammarOK else { return false }

        do {
            try context.save()
            UserDefaults.standard.set(currentSeedVersion, forKey: seedVersionKey)
            return true
        } catch {
            AppLogger.data.error("Failed to save seeded data: \(error)")
            return false
        }
    }

    // MARK: - Vocabulary 시딩

    @discardableResult
    static func seedVocabularyIfNeeded(context: ModelContext) -> Bool {
        guard let url = Bundle.main.url(forResource: "Vocabulary", withExtension: "json") else {
            AppLogger.data.warning("Vocabulary.json not found in bundle")
            return false
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            AppLogger.data.error("Failed to read Vocabulary.json: \(error)")
            return false
        }

        let dtos: [VocabularyDTO]
        do {
            dtos = try JSONDecoder().decode([VocabularyDTO].self, from: data)
        } catch {
            AppLogger.data.error("Failed to decode Vocabulary.json: \(error)")
            return false
        }

        guard let existingMap = fetchExistingVocabularyMap(context: context) else {
            return false
        }

        var insertedCount = 0
        var updatedCount = 0
        for dto in dtos {
            let incomingVersion = dto.dataVersion ?? 1
            if let existing = existingMap[dto.wordID] {
                if incomingVersion > existing.dataVersion {
                    existing.english = dto.english
                    existing.korean = dto.korean ?? ""
                    existing.pronunciation = dto.pronunciation ?? ""
                    existing.partOfSpeech = dto.partOfSpeech ?? ""
                    existing.frequencyLevel = dto.frequencyLevel ?? 1
                    existing.exampleSentence = dto.exampleSentence ?? ""
                    existing.exampleTranslation = dto.exampleTranslation ?? ""
                    existing.category = dto.category ?? ""
                    existing.synonyms = dto.synonyms ?? ""
                    existing.dataVersion = incomingVersion
                    updatedCount += 1
                }
                continue
            }

            let vocab = Vocabulary(
                wordID: dto.wordID,
                english: dto.english,
                // 다중 의미 단어는 meanings 배열 내부에 korean이 있으므로 플랫 필드는 빈 문자열이 됨
                korean: dto.korean ?? "",
                pronunciation: dto.pronunciation ?? "",
                partOfSpeech: dto.partOfSpeech ?? "",
                frequencyLevel: dto.frequencyLevel ?? 1,
                exampleSentence: dto.exampleSentence ?? "",
                exampleTranslation: dto.exampleTranslation ?? "",
                category: dto.category ?? "",
                synonyms: dto.synonyms ?? "",
                dataVersion: incomingVersion
            )
            context.insert(vocab)

            // 다중 의미 삽입
            if let meaningDTOs = dto.meanings {
                for mDTO in meaningDTOs {
                    let meaning = VocabularyMeaning(
                        meaningID: mDTO.meaningID,
                        pos: mDTO.pos ?? "",
                        korean: mDTO.korean ?? "",
                        exampleSentence: mDTO.exampleSentence ?? "",
                        exampleTranslation: mDTO.exampleTranslation ?? "",
                        synonyms: mDTO.synonyms ?? "",
                        order: mDTO.order ?? 1
                    )
                    meaning.vocabulary = vocab
                    context.insert(meaning)
                }
            }

            insertedCount += 1
        }

        if insertedCount > 0 || updatedCount > 0 {
            AppLogger.data.info("Vocabulary sync: inserted \(insertedCount), updated \(updatedCount)")
        } else {
            AppLogger.data.debug("Vocabulary data already up to date")
        }
        return true
    }

    // MARK: - Grammar 시딩

    @discardableResult
    static func seedGrammarIfNeeded(context: ModelContext) -> Bool {
        guard let url = Bundle.main.url(forResource: "Grammar", withExtension: "json") else {
            AppLogger.data.warning("Grammar.json not found in bundle")
            return false
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            AppLogger.data.error("Failed to read Grammar.json: \(error)")
            return false
        }

        let dtos: [GrammarDTO]
        do {
            dtos = try JSONDecoder().decode([GrammarDTO].self, from: data)
        } catch {
            AppLogger.data.error("Failed to decode Grammar.json: \(error)")
            return false
        }

        guard let existingMap = fetchExistingGrammarMap(context: context) else {
            return false
        }

        var insertedCount = 0
        var updatedCount = 0
        for dto in dtos {
            let incomingVersion = dto.dataVersion ?? 1
            if let existing = existingMap[dto.grammarID] {
                if incomingVersion > existing.dataVersion {
                    existing.title = dto.title
                    existing.explanation = dto.explanation
                    existing.toeicPart = dto.toeicPart ?? ""
                    existing.difficultyLevel = dto.difficultyLevel ?? 1
                    existing.correctExample = dto.correctExample ?? ""
                    existing.incorrectExample = dto.incorrectExample ?? ""
                    existing.tip = dto.tip ?? ""
                    existing.category = dto.category ?? ""
                    existing.blankTarget = dto.blankTarget ?? ""
                    existing.distractors = dto.distractors ?? ""
                    existing.quizType = dto.quizType ?? "grammar"
                    existing.dataVersion = incomingVersion
                    updatedCount += 1
                }
                continue
            }

            let grammar = Grammar(
                grammarID: dto.grammarID,
                title: dto.title,
                explanation: dto.explanation,
                toeicPart: dto.toeicPart ?? "",
                difficultyLevel: dto.difficultyLevel ?? 1,
                correctExample: dto.correctExample ?? "",
                incorrectExample: dto.incorrectExample ?? "",
                tip: dto.tip ?? "",
                category: dto.category ?? "",
                blankTarget: dto.blankTarget ?? "",
                distractors: dto.distractors ?? "",
                quizType: dto.quizType ?? "grammar",
                dataVersion: incomingVersion
            )
            context.insert(grammar)
            insertedCount += 1
        }

        if insertedCount > 0 || updatedCount > 0 {
            AppLogger.data.info("Grammar sync: inserted \(insertedCount), updated \(updatedCount)")
        } else {
            AppLogger.data.debug("Grammar data already up to date")
        }
        return true
    }

    // MARK: - Private Helpers

    private static func fetchExistingVocabularyMap(context: ModelContext) -> [String: Vocabulary]? {
        do {
            let existing = try context.fetch(FetchDescriptor<Vocabulary>())
            return Dictionary(existing.map { ($0.wordID, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            AppLogger.data.error("Failed to fetch existing vocabulary: \(error)")
            return nil
        }
    }

    private static func fetchExistingGrammarMap(context: ModelContext) -> [String: Grammar]? {
        do {
            let existing = try context.fetch(FetchDescriptor<Grammar>())
            return Dictionary(existing.map { ($0.grammarID, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            AppLogger.data.error("Failed to fetch existing grammar: \(error)")
            return nil
        }
    }
}
