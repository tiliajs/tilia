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

  # The second edit takes the rejection of the first one away. The tab had not
  # heard of it: the person still saw the first edit.

  Scenario: an edit made before its tab heard of a refusal has the refused edit too
    When the remote rejects "cat.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    And the replies to tab "A" are held
    And time passes
    And the remote stops rejecting "cat.es"
    And tab "A" sets translation of "cat.es" to "el gato"
    And the replies to tab "A" arrive
    And time passes
    Then the remote should have "cat.es el gato 3"
    And tab "A" should have 0 rejected

  # The remote has no such card: the second write is a new card, not a change.

  Scenario: an edit made before its tab heard that its new card was refused is a new card
    When the remote rejects "rain.es" with "forbidden"
    And tab "A" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the replies to tab "A" are held
    And time passes
    And the remote stops rejecting "rain.es"
    And tab "A" sets seen of "rain.es" to "3"
    And the replies to tab "A" arrive
    Then the push of "rain.es" should have no base
    And tab "A" should show "rain.es lluvia 3"
    When time passes
    Then the remote should have "rain.es lluvia 3"
    And tab "A" should have 0 rejected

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

  # A heartbeat with no answer starts another worker. "I forgot you" is an answer.

  Scenario: a tab that slept connects one time
    When the remote supports live queries
    And tab "C" opens the "French" deck
    And time passes
    And tab "C" freezes
    And 6 minutes pass
    And tab "C" wakes up
    And 15 seconds pass
    And 15 seconds pass
    Then tab "C" should have asked 2 times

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

  Scenario: a write in an old tab is sent one time by the new worker
    When the reads of local storage are held
    And tab "N" opens the deck in a new version
    And tab "A" sets seen of "cat.es" to "3"
    And the reads of local storage answer
    And time passes
    Then the remote should have "cat.es gato 3"
    And the remote push should have been attempted 1 time
    And tab "A" should have 0 pending

  # An old tab does not bring its worker back: it would take the outbox from
  # the new one.

  Scenario: an old tab does not start its worker again
    When tab "N" opens the deck in a new version
    And the browser stops the worker
    And 1 minutes pass
    Then 3 workers should have started
    And tab "N" should show "cat.es gato 0"
    And tab "N" should have been replaced 0 times

  # A tab can do all this as it opens, before the worker said a word to it.

  Scenario: a write of a tab that just opened is sent one time
    When tab "C" opens the deck and writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    Then the remote should have "rain.es lluvia 0"
    And the remote push should have been attempted 1 time

  Scenario: a write made before the next worker speaks is sent one time
    When the browser stops the worker
    And 15 seconds pass
    And the replies of the worker are held
    And 15 seconds pass
    And tab "A" sets seen of "cat.es" to "3"
    And the replies arrive
    And time passes
    Then the remote push should have been attempted 1 time
    And the remote should have "cat.es gato 3"
    And tab "A" should have 0 pending

  Scenario: a delivery to a tab that just opened reaches the others
    When tab "A" clears the store
    And time passes
    And tab "C" opens the deck and receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    Then tab "B" should show "cat.es el gato 4"

  Scenario: a delivery to a tab that just opened is told one time
    When I go "offline"
    And tab "C" opens the deck and receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And the browser stops the worker
    And 15 seconds pass
    And 15 seconds pass
    Then tab "B" should show "cat.es el gato 5"
    And tab "C" should show "cat.es el gato 5"

  # ==== Clear

  # The worker deletes, and every tab forgets. What a tab made before it heard
  # of a clear never reaches the store after it.

  Scenario: a clear in one tab empties the storage and every tab
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" clears the store
    Then the clear of tab "A" should be over
    And local storage should be empty
    And tab "A" should have 0 pending
    And tab "B" should have 0 pending
    And tab "A" should be offline with no data
    And tab "B" should be offline with no data

  Scenario: an open view asks again after a clear
    When tab "A" clears the store
    And time passes
    Then tab "A" should show "cat.es gato 0"
    And tab "B" should show "cat.es gato 0"
    And local should have "cat.es gato 0"

  # A tab that closed said nothing, and its views are still open in the worker.

  Scenario: a tab that is gone does not bring the rows back after a clear
    When tab "A" disappears
    And tab "B" disappears
    And tab "C" opens the "French" deck
    And tab "C" clears the store
    And time passes
    Then local should not have "cat.es"

  Scenario: a clear is over when storage is empty
    When I go "offline"
    And the reads of local storage are held
    And tab "A" clears the store
    Then the clear of tab "A" should not be over
    When the reads of local storage answer
    Then the clear of tab "A" should be over
    And local storage should be empty

  Scenario: a clear fails when storage keeps its entries
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And every transaction aborts
    And tab "A" clears the store
    Then the clear of tab "A" should have failed
    And tab "A" should have 0 pending
    When transactions succeed again
    And tab "A" clears the store
    Then the clear of tab "A" should be over
    And local storage should be empty

  # The next worker reads what the first clear did not delete.

  Scenario: a clear asked again after one that failed is done by the next worker
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And every transaction aborts
    And tab "A" clears the store
    Then the clear of tab "A" should have failed
    When transactions succeed again
    And the browser stops the worker
    And tab "A" clears the store
    And 15 seconds pass
    And 15 seconds pass
    Then the clear of tab "A" should be over
    And local storage should be empty
    And tab "A" should have 0 pending

  Scenario: two tabs that clear together make one clear
    When I go "offline"
    And the reads of local storage are held
    And tab "A" clears the store
    And tab "B" clears the store
    And the reads of local storage answer
    Then the clear of tab "A" should be over
    And the clear of tab "B" should be over
    And local storage should be empty

  Scenario: a clear that the worker did not finish is done by the next one
    When I go "offline"
    And the reads of local storage are held
    And tab "A" clears the store
    And the browser stops the worker
    And the reads of local storage answer
    Then the clear of tab "A" should not be over
    When 15 seconds pass
    And 15 seconds pass
    Then the clear of tab "A" should be over
    And local storage should be empty
    And tab "B" should be offline with no data

  Scenario: a clear loses the writes that no worker took
    When the browser stops the worker
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" clears the store
    Then tab "A" should have 0 pending
    When 15 seconds pass
    And 15 seconds pass
    And time passes
    Then the clear of tab "A" should be over
    And the remote push should have been attempted 0 times
    And the remote should have "cat.es gato 0"

  # Sent again after another clear, it would delete the rows of the next person.

  Scenario: a clear sent again does not delete what came after another one
    When I go "offline"
    And the browser stops the worker
    And tab "A" clears the store
    And tab "A" freezes
    And 15 seconds pass
    And 15 seconds pass
    And tab "B" clears the store
    And tab "B" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And tab "A" wakes up
    And 15 seconds pass
    And 15 seconds pass
    Then the clear of tab "A" should be over
    And tab "B" should have 1 pending
    And tab "B" should show "rain.es lluvia 0"
    And local should have "rain.es lluvia 0"

  # The tab asks before a worker said a word to it.

  Scenario: a clear of a tab that just opened does not delete what came after another one
    When I go "offline"
    And the reads of local storage are held
    And tab "C" opens the deck and clears the store
    And tab "C" freezes
    And the browser stops the worker
    And the reads of local storage answer
    And 15 seconds pass
    And 15 seconds pass
    And tab "B" clears the store
    And tab "B" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And tab "C" wakes up
    And 15 seconds pass
    And 15 seconds pass
    Then the clear of tab "C" should be over
    And tab "B" should have 1 pending
    And local should have "rain.es lluvia 0"

  Scenario: a write that no worker took is lost at a clear
    When the browser stops the worker
    And tab "B" sets seen of "cat.es" to "3"
    And tab "B" freezes
    And 15 seconds pass
    And 15 seconds pass
    And tab "A" clears the store
    And tab "B" wakes up
    And 15 seconds pass
    And 15 seconds pass
    And time passes
    Then tab "B" should have 0 pending
    And tab "B" should show "cat.es gato 0"
    And the remote should have "cat.es gato 0"

  # A store in memory forgets its clears too. The write came after them.

  Scenario: a write that no worker took is kept when storage forgot an old clear
    When tab "A" clears the store
    And time passes
    And the browser stops the worker
    And the browser deletes local storage
    And tab "A" sets seen of "cat.es" to "3"
    And 15 seconds pass
    And 15 seconds pass
    And time passes
    Then the remote should have "cat.es gato 3"

  Scenario: a write that was on its way during a clear does not reach the store after it
    When I go "offline"
    And the replies to tab "B" are held
    And tab "A" clears the store
    And tab "B" sets seen of "cat.es" to "3"
    Then tab "A" should be offline with no data
    And local storage should be empty
    When the replies to tab "B" arrive
    Then tab "B" should have 0 pending
    And tab "B" should be offline with no data

  # The tab put the first card aside, because its own edit had no answer yet.

  Scenario: a card put aside before a clear does not come back
    When the replies to tab "A" are held
    And tab "B" sets seen of "cat.es" to "5"
    And tab "B" clears the store
    And tab "A" sets seen of "cat.es" to "3"
    And the replies to tab "A" arrive
    And time passes
    And I go "offline"
    And tab "B" removes "cat.es"
    And tab "A" removes "cat.es"
    Then tab "A" should show "dog.es perro 0"
    And tab "A" should not show "cat.es"

  Scenario: a delivery that was on its way during a clear does not reach the store after it
    When I go "offline"
    And the replies to tab "B" are held
    And tab "A" clears the store
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    Then tab "A" should be offline with no data

  Scenario: a delivery to a tab that slept through a clear does not reach the store after it
    When I go "offline"
    And the browser stops the worker
    And tab "B" freezes
    And 15 seconds pass
    And 15 seconds pass
    And tab "A" clears the store
    And tab "B" wakes up
    And the replies to tab "B" are held
    And 15 seconds pass
    And 15 seconds pass
    And tab "B" receives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    And the replies to tab "B" arrive
    Then tab "A" should be offline with no data

  Scenario: a second clear is over when storage is empty again
    When I go "offline"
    And tab "A" clears the store
    And the reads of local storage are held
    And tab "C" opens the deck and clears the store
    Then the clear of tab "C" should not be over
    When the reads of local storage answer
    Then the clear of tab "C" should be over

  Scenario: a write that arrives while the store is cleared is not sent
    When the reads of local storage are held
    And tab "A" clears the store
    And tab "B" sets seen of "cat.es" to "3"
    And time passes
    And the reads of local storage answer
    And time passes
    Then the remote should have "cat.es gato 0"
    And tab "B" should have 0 pending

  Scenario: a tab that opens while the store is cleared shows nothing from before
    When I go "offline"
    And the reads of local storage are held
    And tab "A" clears the store
    And tab "C" opens the deck
    And the reads of local storage answer
    Then tab "C" should be offline with no data

  Scenario: a worker does not tick while it clears the store
    When I go "offline"
    And the reads of local storage are held
    And tab "A" clears the store
    And 15 seconds pass
    And 15 seconds pass
    And 15 seconds pass
    Then 1 worker should have started
    When the reads of local storage answer
    Then the clear of tab "A" should be over
    And local storage should be empty

  Scenario: a clear in an old tab goes to the new worker
    When tab "N" opens the deck in a new version
    And time passes
    And I go "offline"
    And tab "A" clears the store
    Then the clear of tab "A" should be over
    And local storage should be empty
    And tab "N" should be offline with no data
    And tab "B" should not show "cat.es"

  Scenario: a clear in a new tab empties the old ones
    When I go "offline"
    And tab "N" opens the deck in a new version
    And the replies to tab "B" are held
    And tab "N" clears the store
    And tab "B" sets seen of "cat.es" to "3"
    Then tab "A" should not show "cat.es"
    And tab "N" should be offline with no data
    When the replies to tab "B" arrive
    Then tab "B" should have 0 pending
    And tab "B" should not show "cat.es"
    And local storage should be empty

  # The old worker no longer says what is pending and what was rejected.

  Scenario: a clear in a new tab takes the rejections from the old ones
    When the remote rejects "cat.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    And time passes
    And I go "offline"
    And tab "A" sets seen of "dog.es" to "3"
    Then tab "B" should have 1 rejected
    And tab "B" should have 1 pending
    When tab "N" opens the deck in a new version
    And tab "N" clears the store
    Then tab "B" should have 0 rejected
    And tab "B" should have 0 pending

  Scenario: a write in an old tab after a clear goes to the new worker
    When tab "N" opens the deck in a new version
    And time passes
    And tab "N" clears the store
    And time passes
    And tab "A" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then tab "A" should have 0 pending
    And tab "N" should show "rain.es lluvia 0"

  # The old worker ends its work before it gives its name up.

  Scenario: a new version waits for the clear of the old worker
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And the reads of local storage are held
    And tab "A" clears the store
    And tab "N" opens the deck in a new version
    And the next 4 reads of local storage answer
    Then the clear of tab "A" should not be over
    When the reads of local storage answer
    Then the clear of tab "A" should be over
    And local storage should be empty
    And tab "N" should have 0 pending
    And tab "N" should be offline with no data

  Scenario: an edit made while a new version opens is not lost
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" sets seen of "cat.es" to "4" while tab "N" opens a new version
    Then tab "N" should have 1 pending
    And tab "N" should show "cat.es gato 4"
    When I go "online"
    And time passes
    Then the remote should have "cat.es gato 4"

  Scenario: two new versions open at the same time
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And the reads of local storage are held
    And tab "A" clears the store
    And tab "N" opens the deck in a new version
    And tab "O" opens the deck in a newer version
    And the reads of local storage answer
    Then the clear of tab "A" should be over
    And tab "N" should have been replaced 1 time
    When tab "N" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then tab "O" should show "rain.es lluvia 0"

  # The browser froze it, so it does not answer.

  Scenario: an old worker that does not answer does not block the new one
    When I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And the worker of version "1" hears no other worker
    And tab "N" opens the deck in a new version
    Then tab "N" should have 0 pending
    When the old worker has had its time
    Then tab "N" should have 1 pending
    And tab "N" should show "cat.es gato 3"
    And tab "A" should have been replaced 1 time

  # ==== Another version of the messages

  Scenario: a tab that does not know the messages of its worker is told to reload
    When the workers speak version "2" of the messages
    And tab "A" freezes
    And the browser stops the worker
    And tab "C" opens the deck
    And tab "C" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And 15 seconds pass
    And 15 seconds pass
    Then tab "C" should have been replaced 1 time
    And tab "C" should have 1 pending
    And tab "C" should have asked 0 times
    And the remote should not have "rain.es"

  # Both workers clear, each with its own era. The tabs follow the new one.

  Scenario: an old worker that ends its clear late does not lose the next writes
    When I go "offline"
    And the worker of version "1" is slow to read the keys
    And tab "A" clears the store
    And tab "N" opens the deck in a new version
    And the old worker has had its time
    Then the clear of tab "A" should be over
    When the worker of version "1" reads the keys
    And tab "B" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then tab "B" should have 0 pending
    And tab "N" should have 1 pending
    And tab "N" should show "rain.es lluvia 0"

  Scenario: a clear in an old tab waits for the new worker to start again
    When I go "offline"
    And tab "N" opens the deck in a new version
    And the browser stops the new worker
    And tab "A" clears the store
    Then the clear of tab "A" should not be over
    When 15 seconds pass
    And 15 seconds pass
    And 15 seconds pass
    Then the clear of tab "A" should be over
    And local storage should be empty

  # A worker forgets a tab that sleeps, so it does not tell it either.

  Scenario: a tab that slept through a new version is told
    When tab "A" freezes
    And 6 minutes pass
    And tab "N" opens the deck in a new version
    And tab "A" wakes up
    And 15 seconds pass
    Then tab "A" should have been replaced 1 time
    And 2 workers should have started

  Scenario: a tab that slept through a clear in a new tab shows nothing from before
    When tab "A" freezes
    And 6 minutes pass
    And I go "offline"
    And tab "N" opens the deck in a new version
    And tab "N" clears the store
    And tab "A" wakes up
    And 15 seconds pass
    Then tab "A" should not show "cat.es"
    When tab "A" writes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then tab "N" should show "rain.es lluvia 0"

  # ==== Scopes

  Scenario: a store in the page has no scopes
    When tab "P" opens the deck with its store in the page
    Then tab "P" should have no scopes

  Scenario: a worker with no scopes in its configuration says so
    When tab "A" keeps the "Spanish" deck
    Then the console of the worker should say "`keep`, `release` and `drop` need `scopes` in the configuration of the store"
    And tab "A" should not keep "Spanish"

  # A transaction of a tab travels as one message.

  Scenario: the writes of a transaction of a tab go in one push
    When tab "A" writes in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then tab "A" should show "rain.es lluvia 0"
    And tab "B" should show "snow.es nieve 0"
    And the remote push should have been attempted 1 time
    And push 1 should have "rain.es, snow.es"
    When time passes
    Then tab "A" should have 0 pending

  # The new worker reads "cat.es" from storage before it takes the writes.

  Scenario: a transaction that no worker took goes whole to the next one
    When the browser stops the worker
    And tab "A" writes in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | cat.es  | spanish | cat     | gato        | 3    |
    Then tab "A" should have 2 pending
    When 15 seconds pass
    And 15 seconds pass
    And time passes
    Then the remote push should have been attempted 1 time
    And push 1 should have "rain.es, cat.es"
    And the remote should have "cat.es gato 3"
    And tab "A" should have 0 pending

  Scenario: a transaction of an old tab goes whole to the new worker
    When tab "N" opens the deck in a new version
    And tab "A" writes in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the remote push should have been attempted 1 time
    And push 1 should have "rain.es, snow.es"

  Scenario: a transaction of a tab that throws changes nothing
    When a transaction of tab "A" throws after it writes
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 3    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then tab "A" should show "cat.es gato 0"
    And tab "A" should not show "rain.es"
    And tab "A" should have 0 pending
    When time passes
    Then the remote push should have been attempted 0 times
    And the remote should not have "rain.es"

  # The browser froze the old worker, and the new one took the storage. The old
  # one wakes, and does not know it yet.

  Scenario: a write that a woken worker takes goes to the new one
    When the browser freezes the worker of version "1"
    And tab "N" opens the deck in a new version
    And the old worker has had its time
    And time passes
    And I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" sets seen of "cat.es" to "4"
    Then tab "N" should show "cat.es gato 4"
    And tab "A" should have been replaced 1 time
    And tab "N" should have 1 pending
    When I go "online"
    And time passes
    And time passes
    Then the remote should have "cat.es gato 4"

  Scenario: a worker that wakes does not write over the new one
    When the browser freezes the worker of version "1"
    And tab "N" opens the deck in a new version
    And the old worker has had its time
    And time passes
    And tab "N" sets seen of "dog.es" to "7"
    And time passes
    And tab "A" receives
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    Then local should have "dog.es perro 7"
