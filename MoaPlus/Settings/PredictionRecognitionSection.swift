import SwiftUI
import Combine

/// 「입력 기록 보드」의 「새모아가 알아차린 것」 칸 (알아차림 재기, 새모아 개선 방안 17번 · 2026-11-29 사용자 「구현해」).
///
/// 1번 목표 「한 자, 한 낱말만 써도 새모아가 뭘 입력하려는지 알아차림」을 숫자로 보여 준다 — 끝낸 단어가 추천 칸에
/// 몇 글자째에 처음 떴는지. 숫자는 키보드가 학습 파일(`PredictionStore`)에 함께 저장한 것을 읽기만 한다(글자 없음).
final class PredictionRecognitionBoardModel: ObservableObject {
    @Published private(set) var stats = PredictionRecognitionStats()

    func reload() {
        stats = PredictionStore.load().model.stats.recognition
    }
}

struct PredictionRecognitionSection: View {
    @StateObject private var board = PredictionRecognitionBoardModel()

    var body: some View {
        let r = board.stats
        Section {
            if r.finishedWords == 0 {
                Text("아직 센 단어가 없습니다. 단어 추천을 켜고 키보드로 글을 치면 쌓입니다.")
                    .font(.callout).foregroundColor(.secondary)
            } else {
                HStack {
                    Text("한 자 안에 알아차림").fontWeight(.semibold)
                    Spacer()
                    Text(percentText(r.beforeTyping + r.atFirstCharacter, of: r.finishedWords))
                        .fontWeight(.semibold)
                }
                row("치기 전에 떠 있음", r.beforeTyping, of: r.finishedWords)
                row("1글자째에 뜸", r.atFirstCharacter, of: r.finishedWords)
                row("2글자째에 뜸", r.atSecondCharacter, of: r.finishedWords)
                row("3글자 넘어 뜸", r.later, of: r.finishedWords)
                row("끝까지 안 뜸", r.neverShown, of: r.finishedWords)
                if r.neverShown > 0 {
                    Text("그중 이미 배운 단어(두 번 넘게 쓴 말) \(r.neverShownKnown)개 — 알고도 못 띄운 것")
                        .font(.caption).foregroundColor(.secondary)
                }
                HStack {
                    Text("아이폰 사전 단어 보여 줌 · 고름")
                    Spacer()
                    Text("\(r.dictionaryShown)번 · \(r.dictionaryAccepted)번").foregroundColor(.secondary)
                }
                HStack {
                    Text("끝낸 단어")
                    Spacer()
                    Text("\(r.finishedWords)개").foregroundColor(.secondary)
                }
                if let since = r.since {
                    HStack {
                        Text("재기 시작")
                        Spacer()
                        Text(Date(timeIntervalSince1970: since), format: .dateTime.month().day().hour().minute())
                            .foregroundColor(.secondary)
                    }
                }
            }
        } header: {
            Text("새모아가 알아차린 것")
        } footer: {
            Text("끝낸 단어마다 그 단어가 추천 칸에 몇 글자째에 처음 떴는지 셉니다. 「치기 전」은 앞 단어 뒤에 이미 떠 있던 것입니다. 「한 자 안에」(치기 전 + 1글자째)가 새모아의 1번 목표 숫자입니다. 단어를 끝내자마자 지운 것은 세지 않고, 친 글은 남기지 않고 숫자만 이 기기에 둡니다. 키보드를 닫으면 새 숫자가 저장됩니다.")
        }
        .onAppear { board.reload() }
    }

    private func row(_ title: String, _ count: Int, of total: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(count)번 · \(percentText(count, of: total))").foregroundColor(.secondary)
        }
    }

    private func percentText(_ count: Int, of total: Int) -> String {
        guard total > 0 else { return "-" }
        return String(format: "%.0f%%", Double(count) / Double(total) * 100)
    }
}
