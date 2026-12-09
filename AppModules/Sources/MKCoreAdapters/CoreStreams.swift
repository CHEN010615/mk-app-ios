import MKCore

public extension AnswerStreamProtocol {
    /// Use one consumer per core stream. Leaving observation keeps the answer running.
    func events() -> AsyncThrowingStream<AnswerEvent, Error> {
        observeCoreStream(next)
    }
}

public extension JobStreamProtocol {
    /// Use one consumer per core stream. Leaving observation keeps the job running.
    func events() -> AsyncThrowingStream<JobEvent, Error> {
        observeCoreStream(next)
    }
}

public extension ChangeStreamProtocol {
    /// Use one consumer per core stream. Get another stream for each additional subscriber.
    func events() -> AsyncThrowingStream<DataChange, Error> {
        observeCoreStream(next)
    }
}

private func observeCoreStream<Event: Sendable>(
    _ next: @escaping @Sendable () async -> Event?
) -> AsyncThrowingStream<Event, Error> {
    AsyncThrowingStream(unfolding: {
        let event = await next()
        // A pending UniFFI call can still return an event after the Swift task is cancelled.
        return Task.isCancelled ? nil : event
    })
}
