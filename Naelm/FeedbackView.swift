//
//  FeedbackView.swift
//  Naelm
//
//  개선사항 전송 — 텍스트 입력 후 개발자에게 이메일 전송
//

import SwiftUI
import MessageUI
import UIKit

// MARK: - Feedback View

struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @FocusState private var isEditorFocused: Bool

    @State private var feedbackText: String = ""
    @State private var showMailComposer: Bool = false
    @State private var showMailUnavailableAlert: Bool = false
    @State private var showSentConfirmation: Bool = false
    @State private var showSendErrorAlert: Bool = false
    @State private var showCopiedToast: Bool = false

    private let developerEmail = "childevnote@gmail.com"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Spacer().frame(height: 8)

                    Image(systemName: "envelope.badge.fill")
                        .font(.system(size: 50))
                        .foregroundStyle(AppColor.primary)

                    VStack(spacing: 8) {
                        Text("개선사항 보내기")
                            .font(.pretendardBold(22))
                        Text("앱 사용 중 불편하거나 개선이 필요한 점을\n자유롭게 작성해주세요.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    // 텍스트 입력
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $feedbackText)
                            .focused($isEditorFocused)
                            .scrollContentBackground(.hidden)
                            .font(.pretendard(15))
                            .frame(minHeight: 150)
                            .padding(8)
                        if feedbackText.isEmpty {
                            Text("불편한 점이나 제안하고 싶은 기능을 적어주세요.")
                                .font(.pretendard(15))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.secondarySystemBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color(.separator).opacity(0.3), lineWidth: 1)
                    )
                    .padding(.horizontal, 24)

                    // 전송 버튼
                    Button {
                        isEditorFocused = false
                        sendFeedback()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "paperplane.fill")
                            Text("전송하기")
                        }
                        .font(.pretendardBold(16))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      ? Color.gray.opacity(0.6)
                                      : AppPalette.forest)
                        )
                    }
                    .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .padding(.horizontal, 24)

                    if showCopiedToast {
                        Text("이메일 주소가 복사되었어요 (\(developerEmail))")
                            .font(.caption)
                            .foregroundStyle(AppColor.primary)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppGradient.background(scheme: colorScheme).ignoresSafeArea())
            .navigationTitle("개선사항")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("완료") { isEditorFocused = false }
                }
            }
            .sheet(isPresented: $showMailComposer) {
                MailComposerView(
                    recipient: developerEmail,
                    subject: "[Naelm] 개선사항 피드백",
                    body: feedbackText,
                    onResult: { result in
                        switch result {
                        case .sent:
                            showSentConfirmation = true
                            feedbackText = ""
                        case .failed:
                            showSendErrorAlert = true
                        default:
                            break
                        }
                    }
                )
            }
            .alert("메일 앱 설정 필요", isPresented: $showMailUnavailableAlert) {
                Button("이메일 주소 복사") {
                    UIPasteboard.general.string = developerEmail
                    showCopiedToast = true
                }
                Button("기본 메일 앱으로 열기") {
                    openMailtoFallback()
                }
                Button("닫기", role: .cancel) {}
            } message: {
                Text("기본 Mail 앱 계정이 설정되어 있지 않아요.\n아래 주소로 직접 보내거나 주소를 복사해주세요.\n\(developerEmail)")
            }
            .alert("전송 실패", isPresented: $showSendErrorAlert) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("메일 전송 중 오류가 발생했어요. 잠시 후 다시 시도해주세요.")
            }
            .alert("전송 완료", isPresented: $showSentConfirmation) {
                Button("확인") { dismiss() }
            } message: {
                Text("소중한 의견 감사합니다!\n검토 후 반영하겠습니다.")
            }
        }
    }

    private func sendFeedback() {
        if MFMailComposeViewController.canSendMail() {
            showMailComposer = true
        } else {
            showMailUnavailableAlert = true
        }
    }

    private func openMailtoFallback() {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = developerEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: "[Naelm] 개선사항 피드백"),
            URLQueryItem(name: "body", value: feedbackText)
        ]
        if let url = components.url {
            openURL(url)
        }
    }
}

// MARK: - Mail Composer UIKit Wrapper

struct MailComposerView: UIViewControllerRepresentable {
    let recipient: String
    let subject: String
    let body: String
    var onResult: ((MFMailComposeResult) -> Void)? = nil

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients([recipient])
        vc.setSubject(subject)
        vc.setMessageBody(body, isHTML: false)
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onResult: onResult)
    }

    class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        var onResult: ((MFMailComposeResult) -> Void)?

        init(onResult: ((MFMailComposeResult) -> Void)?) {
            self.onResult = onResult
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            // 시트 닫힘 완료 후 콜백 호출하여 Alert 누락 방지
            controller.dismiss(animated: true) { [weak self] in
                self?.onResult?(result)
            }
        }
    }
}
