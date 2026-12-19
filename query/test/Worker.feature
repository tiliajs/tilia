Feature: One store for every tab
  An app built as a PWA runs its store in a worker. Every tab asks the same
  one, so there is one outbox and one sync, and each tab still shows a write
  at once.

  Background:
    Given an "online" training app in a worker
    And a set of language cards on a remote
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
      | dog.es | spanish | dog     | perro       | 0    |
    And tab "A" opens the deck
    And tab "B" opens the deck
    And time passes

  Scenario: two tabs share one worker and one fetch
    Then 1 worker should have started
    And the remote fetch should have run 1 time
    And tab "A" should show "cat.es gato 0"
    And tab "B" should show "cat.es gato 0"
    And tab "A" should claim "fresh"

  # A live source keeps the answer of the worker fresh, so no tab asks again.

  Scenario: a tab on a live source does not ask again
    When the remote supports live queries
    And tab "C" opens the "French" deck
    And time passes
    And 5 minutes pass
    Then tab "C" should claim "fresh"
    And tab "C" should have asked 1 time

  Scenario: an answer ages in every tab when the worker is offline
    When I go "offline"
    And 1 minutes pass
    Then tab "A" should claim "local"
    When I go "online"
    And time passes
    Then tab "A" should claim "fresh"

  Scenario: a tab knows that the worker is offline
    When tab "C" opens the "French" deck
    And I go "offline"
    Then tab "C" should be offline with no data

  Scenario: a refresh that fails is told to the tabs that show the deck
    When the remote is failing with "boom"
    And 2 minutes pass
    Then tab "A" should have been told "boom"
    And tab "A" should show "cat.es gato 0"

  Scenario: a write shows at once in its tab, then in the others
    When the replies of the worker are held
    And tab "A" sets seen of "cat.es" to "3"
    Then tab "A" should show "cat.es gato 3"
    And tab "A" should have 1 pending
    And tab "B" should show "cat.es gato 0"
    When the replies arrive
    Then tab "B" should show "cat.es gato 3"
    And tab "A" should have 1 pending
    And tab "B" should have 1 pending
    When time passes
    Then tab "A" should have 0 pending
    And tab "B" should have 0 pending
    And the remote should have "cat.es gato 3"

  Scenario: a stored write is sent one time
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And I go "online"
    And time passes
    Then the remote push should have been attempted 1 time
    And tab "A" should have 0 pending
    And tab "B" should have 0 pending

  Scenario: a remove leaves every tab
    When the replies of the worker are held
    And tab "A" removes "cat.es"
    Then tab "A" should not show "cat.es"
    When the replies arrive
    Then tab "B" should not show "cat.es"
    When time passes
    Then the remote should not have "cat.es"

  Scenario: a delivery to one tab reaches the others
    When tab "A" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    Then tab "A" should show "cat.es el gato 4"
    And tab "B" should show "cat.es el gato 4"

  # What the worker said before it knew of a write arrives after the write.
  # The write stands until the worker says that it holds it.

  Scenario: an answer sent before a write does not undo it
    When tab "B" disappears
    And the replies of the worker are held
    And tab "A" sets seen of "cat.es" to "3"
    And tab "C" opens the deck
    And tab "A" sets seen of "cat.es" to "7"
    And the next reply arrives
    Then tab "A" should show "cat.es gato 7"
    When the replies arrive
    Then tab "A" should show "cat.es gato 7"
    And tab "C" should show "cat.es gato 7"

  Scenario: a write made before the first answer stands over it
    When the replies of the worker are held
    And tab "C" opens the deck
    And tab "C" writes
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 7    |
      | rain.es | spanish | rain    | lluvia      | 1    |
    And tab "C" removes "dog.es"
    And the next reply arrives
    And the next reply arrives
    Then tab "C" should show "cat.es gato 7"
    And tab "C" should show "rain.es lluvia 1"
    And tab "C" should not show "dog.es"

  Scenario: a late answer does not bring back a removed card
    When the remote supports live queries
    And the replies of the worker are held
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    And tab "A" removes "cat.es"
    And the next reply arrives
    Then tab "A" should not show "cat.es"
    When the replies arrive
    Then tab "A" should not show "cat.es"
    And tab "B" should not show "cat.es"

  # A write carries the row its tab showed. Without it, a member that came
  # from the remote meanwhile would pass for one the person changed back.

  Scenario: a write from an old row keeps what came since
    When the replies of the worker are held
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And tab "A" sets seen of "cat.es" to "3"
    Then tab "A" should show "cat.es gato 3"
    When the replies arrive
    Then tab "A" should show "cat.es el gato 3"
    When time passes
    Then the remote should have "cat.es el gato 3"

  Scenario: an edit in place keeps its value over a late delivery
    When the replies of the worker are held
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    And tab "A" edits seen of "cat.es" in place to "3"
    And the replies arrive
    Then tab "A" should show "cat.es gato 3"
    And tab "B" should show "cat.es gato 3"

  Scenario: two tabs edit different members of one card
    When the replies of the worker are held
    And tab "A" sets seen of "cat.es" to "3"
    And tab "B" sets translation of "cat.es" to "el gato"
    And the replies arrive
    Then tab "A" should show "cat.es el gato 3"
    And tab "B" should show "cat.es el gato 3"

  Scenario: two tabs edit the same member and the later write wins
    When the replies of the worker are held
    And tab "A" sets seen of "cat.es" to "3"
    And tab "B" sets seen of "cat.es" to "5"
    And the replies arrive
    Then tab "A" should show "cat.es gato 5"
    And tab "B" should show "cat.es gato 5"
    And tab "A" should have 0 rejected

  Scenario: a rejection is in every tab until one settles it
    When the remote rejects "cat.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    And time passes
    Then tab "A" should have 1 rejected
    And tab "B" should have 1 rejected
    And tab "B" should show "cat.es gato 0"
    When tab "B" discards the rejection
    Then tab "A" should have 0 rejected
    And tab "B" should have 0 rejected

  Scenario: a rejection keeps its identity while others arrive
    When the remote rejects "cat.es" with "forbidden"
    And the remote rejects "dog.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    And time passes
    And tab "B" keeps the rejection
    And tab "A" sets seen of "dog.es" to "3"
    And time passes
    Then tab "B" should have 2 rejected
    And the kept rejection should be the one in tab "B"

  Scenario: a rejected write is retried from another tab
    When the remote rejects "cat.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    And time passes
    And the remote stops rejecting "cat.es"
    And tab "B" retries the rejection
    Then tab "A" should show "cat.es gato 3"
    When time passes
    Then tab "A" should have 0 rejected
    And the remote should have "cat.es gato 3"

  # A stopped worker says nothing. The heartbeat that gets no answer starts
  # another one, and the writes nobody took go to it.

  Scenario: a write made after the worker stopped is not lost
    When the browser stops the worker
    And tab "A" sets seen of "cat.es" to "3"
    Then tab "A" should show "cat.es gato 3"
    When 15 seconds pass
    And 15 seconds pass
    And time passes
    Then 2 workers should have started
    And the remote should have "cat.es gato 3"
    And tab "A" should have 0 pending
    And tab "A" should have 0 rejected
    And tab "B" should show "cat.es gato 3"

  # The new worker has not read the card. The edit is still an edit: refused,
  # it gives the card back, where a refused create would take it away.

  Scenario: an edit is no create for a worker that just started
    When the browser stops the worker
    And I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And 15 seconds pass
    And 15 seconds pass
    And the remote rejects "cat.es" with "forbidden"
    And I go "online"
    And time passes
    Then tab "A" should have 1 rejected
    And tab "A" should have the rejection "updateFailed"
    And tab "A" should show "cat.es gato 0"

  Scenario: a tab that closes lets go of its live source
    When the remote supports live queries
    And 1 minutes pass
    And time passes
    And tab "A" disappears
    And tab "B" disappears
    And 11 minutes pass
    Then the source teardown should have run 1 time

  # A phone freezes the pages behind. One that was forgotten meanwhile is told
  # so at its next heartbeat, and asks again.

  Scenario: a tab that slept catches up
    When tab "A" freezes
    And 6 minutes pass
    And tab "B" sets seen of "cat.es" to "3"
    And time passes
    And tab "A" wakes up
    And 15 seconds pass
    Then tab "A" should show "cat.es gato 3"
    And 1 worker should have started

  Scenario: a new version of the app takes over the outbox
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And tab "N" opens the deck in a new version
    Then 2 workers should have started
    And tab "A" should have been replaced 1 time
    And tab "B" should have been replaced 1 time
    And tab "N" should have been replaced 0 times
    When I go "online"
    And time passes
    Then the remote push should have been attempted 1 time
    And the remote should have "cat.es gato 3"
    And tab "N" should show "cat.es gato 3"

  Scenario: a write in an old tab goes to the new worker
    When tab "N" opens the deck in a new version
    And time passes
    And tab "A" sets seen of "cat.es" to "3"
    Then tab "A" should have 0 pending
    And tab "N" should show "cat.es gato 3"
    When time passes
    Then the remote should have "cat.es gato 3"
    And the remote push should have been attempted 1 time

  # An old tab does not bring its worker back: it would take the outbox from
  # the new one.

  Scenario: an old tab does not start its worker again
    When tab "N" opens the deck in a new version
    And the browser stops the worker
    And 1 minutes pass
    Then 3 workers should have started
    And tab "N" should show "cat.es gato 0"
    And tab "N" should have been replaced 0 times
