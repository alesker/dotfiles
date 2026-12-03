return {
  roles = {
    implementation = {
      agent = "build",
      model = { providerID = "openai", id = "gpt-6.2-sol-fast", variant = "max" },
    },
    review = {
      agent = "review",
      model = { providerID = "openai", id = "gpt-6.2-sol-fast", variant = "max" },
    },
  },
}
