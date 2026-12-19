return {
  roles = {
    implementation = {
      harness = "opencode",
      agent = "build",
      model = { providerID = "openai", id = "gpt-6.2-sol-fast", variant = "max" },
    },
    review = {
      harness = "opencode",
      agent = "review",
      model = { providerID = "openai", id = "gpt-6.2-sol-fast", variant = "max" },
    },
  },
}
