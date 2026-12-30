import Foundation

/// A Claude Code or Codex session on this Mac, for the cat house.
public struct AgentSession: Equatable, Sendable, Identifiable {
    public enum State: String, Sendable { case working, waiting, resting }

    /// A subagent that is running right now.
    public struct Child: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    public var id: String
    public var provider: Provider
    public var name: String
    public var project: String
    public var state: State
    public var children: [Child]

    public init(id: String, provider: Provider, name: String, project: String, state: State, children: [Child] = []) {
        self.id = id; self.provider = provider; self.name = name; self.project = project; self.state = state; self.children = children
    }
}
