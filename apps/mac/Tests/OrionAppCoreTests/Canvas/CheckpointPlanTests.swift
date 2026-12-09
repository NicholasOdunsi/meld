import Foundation
import Testing
@testable import OrionAppCore

struct CheckpointPlanTests {
    @Test func refLowercasesTheStarID() {
        #expect(CheckpointPlan.ref(for: "Star-ABC") == "refs/orion/checkpoints/star-abc")
        #expect(CheckpointPlan.ref(for: "already") == "refs/orion/checkpoints/already")
    }

    @Test func limitIsOneHundred() {
        #expect(CheckpointPlan.limit == 100)
    }

    @Test func logArgumentsAskForTheNewestHundred() {
        let ref = "refs/orion/checkpoints/star-abc"
        #expect(CheckpointPlan.logArguments(ref: ref) == [
            "log", "--format=%H%x09%ct%x09%s", "-n", "100", ref,
        ])
    }

    @Test func snapshotWithAParent() {
        let commands = CheckpointPlan.snapshot(label: "Before your edit", parent: "abc123")
        #expect(commands == [
            ["read-tree", "HEAD"],
            ["add", "-A"],
            ["write-tree"],
            ["commit-tree", "<TREE>", "-p", "abc123", "-m", "Before your edit"],
        ])
    }

    @Test func snapshotWithoutAParentOmitsTheParentFlag() {
        let commands = CheckpointPlan.snapshot(label: "First", parent: nil)
        #expect(commands == [
            ["read-tree", "HEAD"],
            ["add", "-A"],
            ["write-tree"],
            ["commit-tree", "<TREE>", "-m", "First"],
        ])
        let names = commands.flatMap { $0 }
        #expect(!names.contains("checkout"))
        #expect(!names.contains("reset"))
        #expect(!names.contains("stash"))
        #expect(!names.contains("commit"))
    }

    @Test func parseLogReadsShaTimeAndLabel() {
        let output = "abc\t1700000000\tBefore your edit\ndef\t1700000060\tSecond line\n"
        let checkpoints = CheckpointPlan.parseLog(output)
        #expect(checkpoints == [
            Checkpoint(id: "abc", date: Date(timeIntervalSince1970: 1_700_000_000), label: "Before your edit"),
            Checkpoint(id: "def", date: Date(timeIntervalSince1970: 1_700_000_060), label: "Second line"),
        ])
    }

    @Test func parseLogKeepsALabelThatContainsTabs() {
        let checkpoints = CheckpointPlan.parseLog("ok\t10\tHas\t tabs\r\n")
        #expect(checkpoints.map(\.id) == ["ok"])
        #expect(checkpoints.map(\.label) == ["Has\t tabs"])
        #expect(checkpoints.map(\.date) == [Date(timeIntervalSince1970: 10)])
    }

    @Test func parseLogSkipsBrokenLines() {
        let output = "\nnope\nabc\tnot-a-time\tlabel\n\t1\tmissing-sha\n\n"
        #expect(CheckpointPlan.parseLog(output).isEmpty)
        #expect(CheckpointPlan.parseLog("").isEmpty)
    }

    @Test func addedFilesKeepsOnlyAdditions() {
        let output = """
        A\tnew.txt
        M\tchanged.txt
        D\tgone.txt
        A\tdir/file.txt
        R100\told.txt\trenamed.txt
        C100\tfrom.txt\tcopied.txt
        A\t\"odd\\tname.txt\"
        A\t\"\\001hidden\"

        """
        #expect(CheckpointPlan.addedFiles(output) == [
            "new.txt",
            "dir/file.txt",
            "odd\tname.txt",
            "\u{01}hidden",
        ])
    }

    @Test func addedFilesIgnoresBlankOutput() {
        #expect(CheckpointPlan.addedFiles("").isEmpty)
        #expect(CheckpointPlan.addedFiles("M\tonly.txt\n").isEmpty)
    }
}
