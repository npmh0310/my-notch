import Testing
@testable import MyNotch

@Suite struct ShellAliasesTests {
    let home = "/Users/me"

    @Test func readsClaudeConfigDirAliases() {
        let rc = """
        alias claude-work='CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude'
        alias claude-side="CLAUDE_CONFIG_DIR=~/.claude-side claude --verbose"
          alias cw=CLAUDE_CONFIG_DIR=${HOME}/.claude-x claude
        """
        #expect(ShellAliases.parse(rc, home: home) == [
            "/Users/me/.claude-work": "claude-work",
            "/Users/me/.claude-side": "claude-side",
            "/Users/me/.claude-x": "cw",
        ])
    }

    @Test func ignoresOtherCommandsAndComments() {
        let rc = """
        alias code-work='CLAUDE_CONFIG_DIR="$HOME/.claude-work" code --new-window'
        # alias old='CLAUDE_CONFIG_DIR="$HOME/.claude-old" claude'
        export CLAUDE_CONFIG_DIR="$HOME/.claude-work"
        """
        #expect(ShellAliases.parse(rc, home: home).isEmpty)
    }

    @Test func readsCodeAliases() {
        let rc = """
        alias code-vu='CLAUDE_CONFIG_DIR="$HOME/.claude-vu" code --new-window'
        alias claude-vu='CLAUDE_CONFIG_DIR="$HOME/.claude-vu" claude'
        """
        #expect(ShellAliases.parse(rc, home: home, command: "code") == ["/Users/me/.claude-vu": "code-vu"])
    }
}
