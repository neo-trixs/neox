// SendPipelineTests —— 发送协议的四条硬约束。
//
// 幂等（连点只生效一次）· 竞态（旧 ack 晚到不覆盖）· 状态机（非法迁移拒绝）
// · 乐观更新（queued 先入队）。这四条错了就是「消息重复」「已读变未读」
// 「零点几秒的鬼态」，而它们在 UI 上很难复现、很难测 —— 所以放进纯逻辑。

import Testing
@testable import NtUI

@Suite("Send pipeline")
struct SendPipelineTests {
    @Test("乐观入队：先有 queued 状态")
    func enqueueIsOptimistic() {
        var pipeline = NtSendPipeline()
        let envelope = pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat")
        #expect(envelope?.state == .queued)
        #expect(pipeline.state(of: "c1") == .queued)
        #expect(pipeline.pendingCount() == 1)
    }

    @Test("幂等：同一 clientId 重复入队只生效一次")
    func enqueueIsIdempotent() {
        var pipeline = NtSendPipeline()
        #expect(pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat") != nil)
        #expect(pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat") == nil)
        #expect(pipeline.all.count == 1)
    }

    @Test("空白文本不入队")
    func rejectsBlank() {
        var pipeline = NtSendPipeline()
        #expect(pipeline.enqueue(clientId: "c1", text: "   \n ", conversation: "chat") == nil)
        #expect(pipeline.enqueue(clientId: "c1", text: " hi ", conversation: "chat")?.text == "hi")
    }

    @Test("状态机：合法链 queued → sending → sent → read")
    func legalChain() {
        var pipeline = NtSendPipeline()
        _ = pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat")
        let a = pipeline.apply(clientId: "c1", to: .sending)
        let b = pipeline.apply(clientId: "c1", to: .sent)
        let c = pipeline.apply(clientId: "c1", to: .read)
        #expect(a && b && c)
        #expect(pipeline.state(of: "c1") == .read)
    }

    @Test("状态机：非法迁移被拒（已读不能再变发送中）")
    func illegalTransitionsRejected() {
        #expect(!NtSendPipeline.canTransition(from: .read, to: .sending))
        #expect(!NtSendPipeline.canTransition(from: .read, to: .failed))
        #expect(NtSendPipeline.canTransition(from: .failed, to: .queued))
        #expect(!NtSendPipeline.canTransition(from: .sent, to: .queued))

        var pipeline = NtSendPipeline()
        _ = pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat")
        _ = pipeline.apply(clientId: "c1", to: .sending)
        _ = pipeline.apply(clientId: "c1", to: .sent)
        _ = pipeline.apply(clientId: "c1", to: .read)
        let reverted = pipeline.apply(clientId: "c1", to: .sending)
        #expect(!reverted)
        #expect(pipeline.state(of: "c1") == .read, "状态没被旧消息拉回去")
    }

    @Test("竞态：旧 ack 晚到被丢弃（水位线）")
    func staleAckDropped() {
        var pipeline = NtSendPipeline()
        _ = pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat")
        let a = pipeline.apply(clientId: "c1", to: .sending, ackSeq: 10)
        let b = pipeline.apply(clientId: "c1", to: .sent, ackSeq: 11)
        // 旧 ack 9 晚到
        let stale = pipeline.apply(clientId: "c1", to: .sending, ackSeq: 9)
        #expect(a && b)
        #expect(!stale)
        #expect(pipeline.state(of: "c1") == .sent)
    }

    @Test("失败重试：failed → queued 并换新序号")
    func retryResets() {
        var pipeline = NtSendPipeline()
        let first = pipeline.enqueue(clientId: "c1", text: "hi", conversation: "chat")
        _ = pipeline.apply(clientId: "c1", to: .failed)
        let retried = pipeline.retry(clientId: "c1")
        #expect(retried)
        #expect(pipeline.state(of: "c1") == .queued)
        #expect(pipeline.all.first!.seq > (first?.seq ?? 0))
    }

    @Test("协议态 → 渲染态映射（勾标记）")
    func deliveryMapping() {
        #expect(NtSendPipeline.delivery(for: .queued) == .sending)
        #expect(NtSendPipeline.delivery(for: .sending) == .sending)
        #expect(NtSendPipeline.delivery(for: .sent) == .sent)
        #expect(NtSendPipeline.delivery(for: .read) == .read)
        #expect(NtSendPipeline.delivery(for: .failed) == .failed)
    }

    @Test("终态判定")
    func terminalStates() {
        #expect(NtSendState.read.isTerminal)
        #expect(NtSendState.failed.isTerminal)
        #expect(!NtSendState.sent.isTerminal)
        #expect(!NtSendState.queued.isTerminal)
    }
}
