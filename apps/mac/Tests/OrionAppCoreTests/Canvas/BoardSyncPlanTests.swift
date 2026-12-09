import Testing
@testable import OrionAppCore

struct BoardSyncPlanTests {
    @Test func debouncesThenSaves() {
        var plan = BoardSyncPlan(revision: 3)
        #expect(plan.nextSaveTime() == nil)
        plan.edited(at: 10)
        plan.edited(at: 10.5)
        #expect(plan.nextSaveTime() == 11.3)
        #expect(plan.beginSave(at: 11) == nil)
        #expect(plan.beginSave(at: 11.3) == 3)
        #expect(plan.phase == .saving)
        plan.finish(.saved(revision: 4), at: 12)
        #expect(plan.phase == .clean && plan.revision == 4)
    }

    @Test func editsDuringASaveSaveAgain() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        #expect(plan.beginSave(at: 0, force: true) == 1)
        plan.edited(at: 0.2)
        plan.finish(.saved(revision: 2), at: 0.5)
        #expect(plan.phase == .dirty(since: 0.5))
    }

    @Test func retriesThenFails() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        _ = plan.beginSave(at: 1)
        plan.finish(.failed, at: 1)
        #expect(plan.phase == .retrying(at: 3, attempt: 1))
        _ = plan.beginSave(at: 3)
        plan.finish(.failed, at: 3)
        #expect(plan.phase == .retrying(at: 8, attempt: 2))
        _ = plan.beginSave(at: 8)
        plan.finish(.failed, at: 8)
        #expect(plan.phase == .retrying(at: 23, attempt: 3))
        _ = plan.beginSave(at: 23)
        plan.finish(.failed, at: 23)
        #expect(plan.phase == .failed)
        #expect(plan.nextSaveTime() == nil)
        plan.retry(at: 30)
        #expect(plan.beginSave(at: 30) == 1)
    }

    @Test func conflictBlocks() {
        var plan = BoardSyncPlan(revision: 1)
        plan.edited(at: 0)
        _ = plan.beginSave(at: 1)
        plan.finish(.conflict(revision: 5), at: 1)
        #expect(plan.isBlocked)
        plan.edited(at: 2)
        #expect(plan.nextSaveTime() == nil)
        plan.reset(revision: 5)
        #expect(plan.phase == .clean && plan.revision == 5 && !plan.isBlocked)
    }
}
