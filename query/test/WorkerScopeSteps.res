open EpureVitest

// Step definitions for WorkerScope.feature: the world of Worker.feature, with
// `scopes` in the configuration of the store.
given1("an {string} training app in a worker that can keep decks", (given, status: string) =>
  WorkerSteps.world(given, ~scoped=true, status)
)
