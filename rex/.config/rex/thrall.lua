return {
  units = {
    scout = {
      description = "Investigates technical questions, compares alternatives, and recommends solutions based on evidence.",
      harness = "opencode",
      agent = "plan",
      model = { providerID = "openai", id = "gpt-6.3-astra", variant = "max" },
    },
    peon = {
      description = "Primary worker for scoped implementation tasks. Implements features, fixes bugs, refactors code, writes technical documentation, and verifies its own work against the assigned acceptance criteria.",
      harness = "opencode",
      agent = "build",
      model = { providerID = "openai", id = "gpt-6.2-sol", variant = "max" },
    },
    foreman = {
      description = "Independently verifies deliverables against acceptance criteria, identifies regressions, and assesses stalled work.",
      harness = "opencode",
      agent = "outcome-verifier",
      model = { providerID = "openai", id = "gpt-6.3-astra", variant = "max" },
    },
  },
}
