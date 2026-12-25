import OrionAppCore

/// What was typed or said while one of Waly's questions was showing.
struct WalyTypedReply {
    let text: String
    /// The offered answer the words name, word for word or by its letter.
    let picked: Int?
    /// What was circled along with the words. Where the mouse was is left out: it may only be resting there.
    let circles: [WalyCircle]
    let marks: [WalyElementEditor.Mark]
    let session: Int
    /// Sends the words as a request of their own, for when they are not about the question. The
    /// closure given puts the question back if that request cannot be planned.
    let asNewRequest: @MainActor ((@MainActor () -> Void)?) async -> Void
}
