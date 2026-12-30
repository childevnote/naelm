//
//  ContentView.swift
//  Naelm
//
//  NOTE: 메인 UI는 NaelmApp.swift의 RootView에서 관리됩니다.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View { RootView() }
}

#Preview {
    @Previewable @State var auth = AuthenticationManager()
    ContentView()
        .environment(auth)
        .modelContainer(for: [
            Vocabulary.self,
            VocabularyMeaning.self,
            Grammar.self,
            LearningProgress.self,
            UserActivity.self,
            UserProfile.self,
            MonthlyScore.self,
            Friendship.self,
            BookmarkedWord.self,
        ], inMemory: true)
}
