//
//  StudyDeckSelector.swift
//  Naelm
//
//  단어/문법 일일 학습 덱 구성 순수 로직.
//  - 이미 숙달(isMastered)했거나 다음 복습일이 미래(nextReviewDate > now)인 항목을
//    워밍업/메인 덱에서 제외해 세션 간 조기 중복 출제를 방지합니다.
//  - targetScore == 600 및 하위 난이도 혼입 버그를 방지합니다.
//

import Foundation

enum StudyDeckSelector {

    nonisolated static func selectDeck<Item>(
        allItems: [Item],
        dueItems: [Item],
        masteredIDs: Set<String>,
        scheduledFutureIDs: Set<String>,
        scheduledFutureOrder: [Item] = [],
        estimatedLevel: Int,
        targetScore: Int,
        sessionCount: Int,
        srsRatio: Double,
        maxWarmup: Int,
        shuffleMain: Bool = false,
        idOf: (Item) -> String,
        levelOf: (Item) -> Int
    ) -> [Item] {
        guard sessionCount > 0 else { return [] }

        let currentLevelFreq = frequencyLevel(fromEstimatedLevel: estimatedLevel)
        let targetLevels = TOEICScoreRange.frequencyLevels(forTarget: targetScore)
        let higherTargetLevels = targetLevels.filter { $0 > currentLevelFreq }
        let lowerTargetLevels = targetLevels.filter { $0 < currentLevelFreq }

        // 비숙달 & 미학습(미래 복습 대기 아님) 항목만 신규/워밍업 후보로 사용
        let unseenPool = allItems.filter { item in
            let id = idOf(item)
            return !masteredIDs.contains(id) && !scheduledFutureIDs.contains(id)
        }

        // 1) SRS 기한 도래 복습 항목
        let filteredDue = dueItems.filter { !masteredIDs.contains(idOf($0)) }
        let maxSRS = max(0, Int(Double(sessionCount) * srsRatio))
        let srsSlot = min(filteredDue.count, maxSRS)
        let srsItems = Array(filteredDue.prefix(srsSlot))
        let srsIDs = Set(srsItems.map(idOf))

        // 2) 워밍업 (현재 레벨보다 낮고 목표 범위에 포함된 미학습 항목)
        let warmupTargetLevel = max(1, currentLevelFreq - 1)
        let warmupCandidates = unseenPool.filter { item in
            let id = idOf(item)
            let lvl = levelOf(item)
            return !srsIDs.contains(id) && lvl <= warmupTargetLevel && targetLevels.contains(lvl)
        }.shuffled()
        let warmupCount = min(maxWarmup, warmupCandidates.count, max(0, sessionCount - srsSlot))
        let warmupItems = Array(warmupCandidates.prefix(warmupCount))
        let warmupIDs = Set(warmupItems.map(idOf))

        // 3) 메인 덱 (현재 레벨 40% / 상위 목표 레벨 60%; 상위 레벨이 없으면 현재 레벨 100%)
        let remainSlot = max(0, sessionCount - srsSlot - warmupCount)
        var mainDeck: [Item] = []

        if remainSlot > 0 {
            let currentCandidates = unseenPool.filter { item in
                let id = idOf(item)
                return levelOf(item) == currentLevelFreq && !srsIDs.contains(id) && !warmupIDs.contains(id)
            }.shuffled()

            let higherCandidates = unseenPool.filter { item in
                let id = idOf(item)
                return higherTargetLevels.contains(levelOf(item)) && !srsIDs.contains(id) && !warmupIDs.contains(id)
            }.shuffled()

            if !higherTargetLevels.isEmpty {
                let currentCount = min(remainSlot, max(1, Int(Double(remainSlot) * 0.4)))
                let higherCount = max(0, remainSlot - currentCount)
                mainDeck += Array(currentCandidates.prefix(currentCount))
                mainDeck += Array(higherCandidates.prefix(higherCount))
            } else {
                // targetScore == 600 또는 이미 목표 레벨에 도달한 경우: 현재 레벨에서 100% 충당
                mainDeck += Array(currentCandidates.prefix(remainSlot))
            }

            // 4) 단계적 부족분 보충 (목표 범위 외부 유입 최소화 & 미래 복습 대기 항목 마지막)
            if mainDeck.count < remainSlot {
                var usedIDs = Set(mainDeck.map(idOf)).union(srsIDs).union(warmupIDs)

                func appendFrom(_ candidates: [Item]) {
                    for item in candidates {
                        guard mainDeck.count < remainSlot else { break }
                        let id = idOf(item)
                        if usedIDs.insert(id).inserted {
                            mainDeck.append(item)
                        }
                    }
                }

                // 4-1. 현재 레벨 잔여 미학습
                appendFrom(currentCandidates)
                // 4-2. 상위 목표 레벨 잔여 미학습
                appendFrom(higherCandidates)
                // 4-3. 하위 목표 레벨 잔여 미학습
                appendFrom(unseenPool.filter { lowerTargetLevels.contains(levelOf($0)) }.shuffled())
                // 4-4. 목표 범위 밖 미학습 (목표 범위가 모두 소진된 경우에만 허용)
                appendFrom(unseenPool.filter { !targetLevels.contains(levelOf($0)) }.shuffled())
                // 4-5. 모든 미학습이 소진된 경우에만 가장 이른 복습 예정 항목으로 보충
                if !scheduledFutureOrder.isEmpty {
                    appendFrom(scheduledFutureOrder.filter { !masteredIDs.contains(idOf($0)) })
                }
            }
        }

        if shuffleMain {
            mainDeck.shuffle()
        }

        var combined = warmupItems + srsItems + mainDeck
        var seen = Set<String>()
        combined = combined.filter { seen.insert(idOf($0)).inserted }
        return Array(combined.prefix(sessionCount))
    }

    /// estimatedLevel(0~5)을 Vocabulary/Grammar 레벨(1~4)로 변환합니다.
    nonisolated static func frequencyLevel(fromEstimatedLevel level: Int) -> Int {
        guard level > 0 else { return 1 }
        return max(1, min(4, level - 1))
    }
}
