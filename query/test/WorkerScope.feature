Feature: Keep a deck whole for every tab
  The store of the worker is alone with its storage, so it can keep a deck. Any
  tab can ask it to, and each one knows which decks are kept.

  Background:
    Given an "online" training app in a worker that can keep decks
    And a set of language cards on a remote
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
      | dog.es | spanish | dog     | perro       | 0    |
      | cat.fr | french  | cat     | chat        | 0    |
    And tab "A" opens the deck
    And tab "B" opens the deck
    And time passes

  Scenario: every tab knows which decks are kept
    Then tab "A" should have scopes
    When tab "A" keeps the "Spanish" deck
    Then tab "A" should keep "Spanish" as "partial"
    And tab "B" should keep "Spanish" as "partial"
    When time passes
    Then tab "A" should keep "Spanish" as "fresh"
    And tab "B" should keep "Spanish" as "fresh"
    When tab "C" opens the deck
    Then tab "C" should keep "Spanish" as "fresh"
    When tab "B" releases the "Spanish" deck
    Then tab "A" should not keep "Spanish"
    And tab "B" should not keep "Spanish"
    And the follow teardown of "Spanish" should have run 1 time

  Scenario: two tabs that keep one deck share one follow
    When tab "A" keeps the "Spanish" deck
    And tab "B" keeps the "Spanish" deck
    And time passes
    Then the follow of "Spanish" should have opened 1 time

  Scenario: a dropped deck leaves every tab
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "B" drops the "Spanish" deck
    Then tab "A" should not show "cat.es"
    And tab "B" should not show "cat.es"
    And local should not have "cat.es"
    And tab "A" should not keep "Spanish"

  # A change of one claim makes a new list of all the decks.

  Scenario: decks that change one after the other make one list
    When the follow of "Spanish" does not say that it is live
    And the follow of "French" does not say that it is live
    And tab "A" keeps the "Spanish" deck
    And tab "A" keeps the "French" deck
    And time passes
    And the lists of kept decks are counted from now
    And the follow of "Spanish" says that it is live
    And the follow of "French" says that it is live
    Then tab "B" should have heard 1 list of kept decks
    And tab "B" should keep "Spanish" as "fresh"
    And tab "B" should keep "French" as "fresh"

  # ==== The worker stops

  Scenario: a choice made after the worker stopped is not lost
    When the browser stops the worker
    And tab "A" keeps the "Spanish" deck
    And 15 seconds pass
    And 15 seconds pass
    And time passes
    Then tab "A" should keep "Spanish" as "fresh"
    And tab "B" should keep "Spanish" as "fresh"

  # The drop before it still reads, so the worker has not stored the choice.

  Scenario: a choice that the worker did not store is asked again
    When the reads of local storage are held
    And tab "A" drops the "Klingon" deck
    And tab "A" keeps the "Spanish" deck
    And the browser stops the worker
    And the reads of local storage answer
    And 15 seconds pass
    And 15 seconds pass
    Then tab "B" should keep "Spanish" as "partial"

  # Asked before the kept decks are read, the query would be answered as one
  # that nobody asked before.

  Scenario: a new worker answers after it read the kept decks
    When tab "A" keeps the "Spanish" deck
    And time passes
    And I go "offline"
    And the browser stops the worker
    And tab "C" opens the deck
    Then tab "C" should show "cat.es gato 0"
    And tab "C" should claim "local"
    And tab "C" should keep "Spanish" as "local"

  Scenario: a heartbeat before the kept decks are read deletes nothing
    When tab "A" keeps the "Spanish" deck
    And time passes
    And the browser stops the worker
    And the reads of local storage are held
    And tab "C" opens the "French" deck
    And 15 seconds pass
    And the reads of local storage answer
    And 15 seconds pass
    And time passes
    Then local should have "cat.es gato 0"
    And tab "C" should keep "Spanish" as "fresh"

  # ==== Clear

  Scenario: a clear forgets the kept decks in every tab
    When tab "A" keeps the "Spanish" deck
    And time passes
    And I go "offline"
    Then tab "A" should keep "Spanish" as "fresh"
    And tab "B" should keep "Spanish" as "fresh"
    When tab "B" clears the store
    Then the clear of tab "B" should be over
    And tab "B" should already keep no deck
    And tab "A" should already keep no deck
    And local storage should be empty
    And the follow teardown of "Spanish" should have run 1 time
    When tab "A" keeps the "Spanish" deck
    Then tab "B" should keep "Spanish" as "partial"

  Scenario: a choice that was on its way during a clear does not reach the store after it
    When the replies to tab "B" are held
    And tab "A" clears the store
    And tab "B" keeps the "Spanish" deck
    And the replies to tab "B" arrive
    And time passes
    Then tab "A" should not keep "Spanish"
    And the follow of "Spanish" should have opened 0 times

  Scenario: a choice that no worker took is lost at a clear
    When the browser stops the worker
    And tab "B" keeps the "Spanish" deck
    And tab "B" freezes
    And 15 seconds pass
    And 15 seconds pass
    And tab "A" clears the store
    And tab "B" wakes up
    And 15 seconds pass
    And 15 seconds pass
    And time passes
    Then the follow of "Spanish" should have opened 0 times

  # The configuration of the worker can keep the store that it makes.

  Scenario: a clear in the worker while a write reads storage does not block the tabs
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And I go "offline"
    And the reads of local storage are held
    And tab "A" sets seen of "cat.es" to "3"
    And the app clears the store in the worker
    And the reads of local storage answer
    And tab "N" writes
      | id      | deck   | english | translation | seen |
      | rain.fr | french | rain    | pluie       | 0    |
    Then tab "N" should have 1 pending
    And local should have "rain.fr pluie 0"
    And tab "A" should have 0 pending

  # ==== A new version

  # The old worker can still write what it has, so the new one follows from a
  # heartbeat.

  Scenario: a new version follows after the old one has stopped
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the deck in a new version
    Then the follow teardown of "Spanish" should have run 1 time
    And the follow of "Spanish" should have opened 1 time
    And tab "N" should show "cat.es gato 0"
    When 15 seconds pass
    And time passes
    Then the follow of "Spanish" should have opened 2 times
    And tab "N" should keep "Spanish" as "fresh"

  Scenario: a choice made in an old tab goes to the new worker
    When tab "N" opens the deck in a new version
    And tab "A" keeps the "Spanish" deck
    And time passes
    Then tab "N" should keep "Spanish" as "fresh"

  # The old worker has the choice, and a job before it still reads.

  Scenario: a choice that the old worker did not finish goes to the new one
    When the reads of local storage are held
    And tab "A" drops the "Klingon" deck
    And tab "A" keeps the "Spanish" deck
    And tab "N" opens the deck in a new version
    And the reads of local storage answer
    And 15 seconds pass
    And time passes
    Then tab "N" should keep "Spanish" as "fresh"
    And the follow of "Spanish" should have opened 1 time

  # ==== A write from an old screen

  # An old tab still shows what it last had. The new worker has no row in
  # memory, and storage says what the row is now.

  Scenario: a write from an old tab does not bring back a dropped card
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And tab "N" drops the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And tab "A" sets seen of "cat.es" to "3"
    Then local should not have "cat.es"
    When time passes
    Then tab "N" should have 1 rejected
    And tab "N" should have the rejection "updateFailed"
    And local should not have "cat.es"

  Scenario: a write from an old tab does not bring back a dropped card after a restart
    When tab "A" keeps the "Spanish" deck
    And time passes
    And I go "offline"
    And tab "N" opens the "French" deck in a new version
    And tab "N" drops the "Spanish" deck
    And tab "A" sets seen of "cat.es" to "3"
    And the browser stops the new worker
    And the remote rejects "cat.es" with "forbidden"
    And I go "online"
    And 15 seconds pass
    And 15 seconds pass
    And time passes
    Then tab "N" should have 1 rejected
    And local should not have "cat.es"

  Scenario: a remove from an old tab does not bring back a dropped card
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And tab "N" drops the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And tab "A" removes "cat.es"
    And time passes
    Then tab "N" should have 1 rejected
    And local should not have "cat.es"

  Scenario: a write that was on its way during a drop does not bring back the card
    When tab "A" keeps the "Spanish" deck
    And time passes
    And the replies to tab "B" are held
    And tab "A" drops the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And tab "B" sets seen of "cat.es" to "3"
    And the replies to tab "B" arrive
    Then tab "B" should not show "cat.es"
    And tab "A" should not show "cat.es"
    And local should not have "cat.es"
    When time passes
    Then tab "B" should have 1 rejected
    And tab "B" should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a write from an old tab keeps what came since
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And 15 seconds pass
    And time passes
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    Then local should have "cat.es el gato 0"
    And tab "A" should show "cat.es gato 0"
    When tab "A" sets seen of "cat.es" to "3"
    Then local should have "cat.es el gato 0"
    When time passes
    Then the remote should have "cat.es el gato 3"

  Scenario: a write from an old tab keeps the edit that waits
    When tab "A" keeps the "Spanish" deck
    And time passes
    And I go "offline"
    And tab "A" sets seen of "cat.es" to "3"
    And tab "N" opens the "French" deck in a new version
    And tab "A" sets translation of "cat.es" to "el gato"
    Then local should have "cat.es gato 0"
    When I go "online"
    And time passes
    Then the remote should have "cat.es el gato 3"

  Scenario: a second write from an old tab does not bring back a dropped card
    When tab "A" keeps the "Spanish" deck
    And time passes
    And I go "offline"
    And tab "N" opens the deck in a new version
    And tab "N" drops the "Spanish" deck
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" sets seen of "cat.es" to "4"
    Then tab "N" should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a write that waits for storage goes to a newer worker
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And I go "offline"
    And the reads of local storage are held
    And tab "A" sets seen of "cat.es" to "3"
    And tab "O" opens the deck in a newer version
    And the reads of local storage answer
    And I go "online"
    And time passes
    Then the remote should have "cat.es gato 3"
    And tab "O" should show "cat.es gato 3"

  # The second write waits for the first one, which waits for storage.

  Scenario: writes from an old tab keep their order
    When tab "A" keeps the "Spanish" deck
    And time passes
    And tab "N" opens the "French" deck in a new version
    And I go "offline"
    And the reads of local storage are held
    And tab "A" sets seen of "cat.es" to "3"
    And tab "A" edits seen of "cat.es" in place to "4"
    And the reads of local storage answer
    And I go "online"
    And time passes
    And time passes
    Then the remote should have "cat.es gato 4"

  # The old tab hears the new worker while its write waits for storage, and sends
  # it again.

  Scenario: a write from an old tab that waits for storage is sent one time
    When the reads of local storage are held
    And tab "N" opens the deck in a new version
    And tab "A" sets seen of "cat.es" to "3"
    And the reads of local storage answer
    And time passes
    Then the remote should have "cat.es gato 3"
    And the remote push should have been attempted 1 time

  # Nobody heard the first edit. A worker that starts hears the second one.

  Scenario: two edits from an old tab keep their order when the new worker stopped
    When I go "offline"
    And tab "N" opens the deck in a new version
    And the browser stops the new worker
    And tab "A" sets seen of "cat.es" to "3"
    And the reads of local storage are held
    And 15 seconds pass
    And 15 seconds pass
    And tab "A" edits seen of "cat.es" in place to "4"
    And the reads of local storage answer
    And I go "online"
    And time passes
    And time passes
    Then the remote should have "cat.es gato 4"

  Scenario: an error of the app at a write does not stop the worker
    When tab "N" opens the "French" deck in a new version
    And the next push throws
    And tab "A" sets seen of "cat.es" to "3"
    And tab "O" opens the deck in a new version
    Then tab "O" should show "cat.es gato 3"
