import SwiftUI
import ParolaCore

struct LiveReplyBubble: View {
    let live: LiveReply
    let replyID: UUID
    let searchQuery: String
    var mentions = SpeakerMentions.none

    var body: some View {
        let message = ChatMessage(id: replyID, role: .assistant, text: live.shown)
        if ChatSearch.matches(message, query: searchQuery, mentions: mentions) {
            ChatReplyText(blocks: live.display.map { block in block.map { words, _ in mentions.drawn(words) } })
        }
    }
}
