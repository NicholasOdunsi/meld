import OrionAppCore

/// What was typed or said while one of Waly's questions was showing.
struct WalyTypedReply {
    let text: String
    /// The offered answer the words name, word for word or by its letter.
    let picked: Int?
    /// What was circled along with the words.
    let circles: [WalyCircle]
    let pointedAt: WalyCircle?
    let marks: [WalyElementEditor.Mark]
    let session: Int
    /// Sends the words as a request of their own, for when they are not about the question.
    let asNewRequest: @MainActor () async -> Void
    /// Puts the same question back up, for when the words could not be read.
    let askAgain: @MainActor () -> Void
}
