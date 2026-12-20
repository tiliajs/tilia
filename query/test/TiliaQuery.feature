Feature: Language training app

  Background:
    Given an "online" training app
    And a set of language cards on a remote
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
      | dog.es | spanish | dog     | perro       | 0    |
      | cat.fr | french  | cat     | chat        | 0    |
      | dog.fr | french  | dog     | chien       | 0    |

  Scenario: fetch a deck while online
    When I open the "Spanish" deck
    Then I should see loading
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: filter a deck by seen
    Given the remote is updated with
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    When I open the "Spanish" deck filtered by seen "1"
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 1    |


  Scenario: one card from a narrowed query
    Given the remote is updated with
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    When I open one card from the "Spanish" deck filtered by seen "1"
    And time passes
    Then I should see the "fresh" card
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 1    |

  # Rule 4. An empty list is data. Only `one` projects it into "no match",
  # and the absence carries its claim because it ages like any other answer.

  Scenario: a fresh empty result is loaded
    When I open the "Klingon" deck
    And time passes
    Then I should see "fresh" loaded with no rows
    When I open one card from the "Klingon" deck
    Then I should see no data because no "fresh" match
    When I go "offline"
    And 35 seconds pass
    And tick is called
    Then I should see no data because no "local" match

  Scenario: fetch a deck while offline
    When deck "Spanish" is in local db
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: fetch an uncached deck while offline
    When I go "offline"
    And I open the "Spanish" deck
    Then I should see no data because offline
    And the remote fetch should have run 0 times
    When I go "online"
    Then the remote fetch should have run 1 time
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # With no network, an answer ages to "local". The list still hears each edit.

  Scenario: an edit shows in a deck that is offline since a minute
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And 60 seconds pass
    And tick is called
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then I should see "local" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |

  Scenario: go offline while a fetch is in flight
    When I open the "Spanish" deck
    Then I should see loading
    And I go "offline"
    Then I should see no data because offline

  # Rules 1, 2 and 12. A query the store has a record of was answered once and
  # written down, so the store can hand back that answer and say it is the
  # whole of it. A query it has no record of leaves it holding rows and no
  # way to know whether there are others it has never seen: it says so, and
  # the claim is `partial`. Holding nothing is not an empty answer either —
  # the engine waits, or gives up.

  Scenario: an unregistered query is answered by a scan and claims partial
    When deck "Spanish" is in local db
    And I restart the app
    And the query registry is empty
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "partial" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |


  Scenario: a partial answer climbs to fresh when the remote answers
    When deck "Spanish" is in local db
    And I restart the app
    And the query registry is empty
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "partial" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When I go "online"
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: a partial answer that loses its last row is still not an answer
    When deck "Spanish" is in local db
    And I restart the app
    And the query registry is empty
    And I go "offline"
    And I open the "Spanish" deck
    And I remove "cat.es"
    Then I should see "partial" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
    When I remove "dog.es"
    Then I should see no data because offline

  # Rule 15. A keyspace with an index of its own can do what a scan cannot:
  # find the rows of a query it has no record of, and certify that they are
  # all of them. Whoever writes the keyspace writes this, because only they
  # know how the rows are stored.

  Scenario: an indexed store certifies its answer and claims local
    When deck "Spanish" is in local db
    And the local store has an index
    And I restart the app
    And the query registry is empty
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # Rule 16. No persistence is not a second mode: it is a keyspace that
  # forgets when the process does, down the same code path.

  Scenario: an app with no persistence still answers from memory
    When the app has no persistence
    And I open the "Spanish" deck
    And time passes
    And I close the deck
    And 6 minutes pass
    And tick is called
    And query "Spanish" should be dropped from memory
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # The engine holds one live object per row, and `item` hands it out so a
  # store can merge in place. A local answer reads JSON copies back from the
  # keyspace: a row still live must answer as the live object, never as its
  # copy, or a kept reference is orphaned while the list moves on.

  Scenario: a local answer keeps the live object
    When I open one card from the "Spanish" deck filtered by seen "0"
    And I open the "Spanish" deck
    And time passes
    And I keep the visible card
    And I close the deck
    And 6 minutes pass
    And tick is called
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And the kept card should be the listed object

  Scenario: an empty partial waits while the remote may still answer
    When the local store holds nothing
    And I open the "Spanish" deck
    Then I should see loading
    When I go "offline"
    Then I should see no data because offline


  Scenario: one card over an empty partial is not a miss
    When the local store holds nothing
    And I open one card from the "Spanish" deck
    Then I should see loading
    When I go "offline"
    Then I should see no data because offline

  Scenario: a subscription updates a visible card
    When I open the "Spanish" deck
    And time passes
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  Scenario: a subscription adds a card to its deck
    When I open the "Spanish" deck
    And time passes
    And the subscription changes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then I should see "fresh" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |

  Scenario: a subscription removes a card from its deck
    When I open the "Spanish" deck
    And time passes
    And the subscription removes "cat.es"
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |

  Scenario: remote values merge with every local state
    When I open the "Spanish" deck
    And time passes
    And merge calls are cleared
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the subscription changes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 2    |
    And I remove "cat.es"
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    Then merge should have received
      | context | id      | base | edited | remote |
      | clean   | cat.es  | 0    |        | 1      |
      | created | rain.es |      | 0      | 1      |
      | updated | dog.es  | 0    | 1      | 2      |
      | removed | cat.es  | 1    |        | 2      |

  Scenario: remote truth wins when merge rejects an update
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And the merge rejects remote values
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 2    |
    And status should have rejection
      | kind            | id     | base | edited | message |
      | update conflict | cat.es | 0    | 9      |         |

  Scenario: update a card while online
    When I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And time passes
    Then remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
    And local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  Scenario: update a card while offline
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  Scenario: remote data becomes local after refresh timeout
    When I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And I go "offline"
    And 35 seconds pass
    And tick is called
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # Rule 3. A refresh asks the store again and the store answers from local
  # storage first; that must not pull a fresh result back down. Refresh opens
  # at 30s, demotion waits for the buffer until 33.75s, so this runs in the
  # window where a weaker answer would be visible.

  Scenario: a refresh does not weaken a result while it is in flight
    When deck "Spanish" is in local db
    And I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When 31 seconds pass
    And tick is called
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: an open deck is refreshed after the refresh timeout
    When I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And 35 seconds pass
    And tick is called
    And time passes
    Then I should see "fresh" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |

  Scenario: an open deck is not refreshed before the refresh timeout
    When I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And 10 seconds pass
    And tick is called
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: a closed deck is not refreshed
    When I open the "Spanish" deck
    And time passes
    And I close the deck
    And 35 seconds pass
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And tick is called
    And time passes
    Then local should have
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |

  Scenario: an open deck is kept in memory after the memory timeout
    And I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And 6 minutes pass
    And tick is called
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  Scenario: a closed deck is dropped from memory after the memory timeout
    When I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And I close the deck
    And 6 minutes pass
    And tick is called
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: a closed deck is purged from local storage after the local timeout
    And deck "Spanish" is in local db
    And I go "offline"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And I close the deck
    And 6 minutes pass
    And tick is called
    Then local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And 31 days pass
    And tick is called
    Then local should not have "cat.es"

  Scenario: local purge does not run on every tick
    And deck "Spanish" is in local db
    And I go "offline"
    And I open the "Spanish" deck
    And I close the deck
    And 28 days pass
    And tick is called
    And 3 days pass
    And tick is called
    Then local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And 2 days pass
    And tick is called
    Then local should not have "cat.es"

  Scenario: a card deleted on the remote is swept from local at the next purge
    When I open the "Spanish" deck
    And time passes
    Then local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And the remote removes "cat.es"
    And 35 seconds pass
    And tick is called
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
    And local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And 4 days pass
    And tick is called
    Then local should not have "cat.es"

  Scenario: a card updated while offline reaches the remote on reconnect
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then status should have 1 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    When I go "online"
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |

  # `tick` is the engine's only heartbeat: a transient push failure leaves the
  # batch pending, and nothing else is going to notice that it is time to try
  # again. An application that is online and idle must still drain its outbox.

  Scenario: a transient push failure is retried on the next tick
    When I open the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And time passes
    Then status should have 1 pending
    And the remote push should have been attempted 1 time
    When the remote push recovers
    And tick is called
    And time passes
    Then the remote push should have been attempted 2 times
    And status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |

  # Per-operation outcomes. `conflict` hands back the server's row and keeps
  # the write pending so it rebases; `reject` refuses one write and leaves the
  # others alone, because order does not imply dependency. `fail` speaks for
  # every operation in the push that has not been answered, and `Transient`
  # ends the push without answering anything.

  Scenario: a conflict rebases one operation and pushes the merged value
    When I open the "Spanish" deck
    And time passes
    # The server moved on before our write left: it holds version 7 and will
    # answer this id with `conflict` once.
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 7       |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And time passes
    Then status should have 1 pending
    When 35 seconds pass
    And tick is called
    And time passes
    Then status should have 0 pending
    # Papabase accepts an incoming version of 0 and stores `actual + 1`; the
    # rebased write carries no version.
    And remote should have
      | id     | english | translation | seen | version |
      | cat.es | Cat     | gato        | 1    | 8       |

  # A write that the merge leaves as it was gets the same answer again, at
  # each heartbeat and forever. It is recorded, and not sent a second time.

  Scenario: a conflict that the merge does not change is recorded
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And the remote conflicts "rain.es" with
      | id      | deck    | english | translation | seen | version |
      | rain.es | spanish | rain    | lluvia      | 0    | 1       |
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 3    |
    And time passes
    Then status should have 0 pending
    And the conflict for "rain.es" should hold
      | side   | english | translation | seen |
      | edited | rain    | lluvia      | 3    |
      | remote | rain    | lluvia      | 0    |
    And the remote push should have been attempted 1 times

  # The rebase can come before the answer: a delivery changes the write while
  # the push that carried the old one is still out.

  Scenario: a write rebased while its push was out is sent again
    When the app merges by member and ignores "version"
    And I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 7       |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And the subscription changes
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 7       |
    And time passes
    Then status should have 1 pending
    And status should have 0 rejected

  # A row has one write out at a time. What the person does meanwhile waits, as
  # its last state, and then starts from the row that the remote saved.

  Scenario: quick edits of one card send the first and the last
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    Then the remote push should have been attempted 1 time
    And status should have 1 pending
    And the screen should show "cat.es cat gato 3"
    When time passes
    Then the remote push should have been attempted 2 times
    And the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 1    |
    And the screen should show "cat.es cat gato 3"
    When time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And remote should have
      | id     | english | translation | seen | version |
      | cat.es | cat     | gato        | 3    | 3       |

  Scenario: a write that waits takes what the remote changed in the row
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 1       |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 1    |
    And time passes
    Then status should have 1 pending
    And status should have 0 rejected
    And the screen should show "cat.es Cat el gato 1"
    When tick is called
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | Cat     | el gato     | 1    |

  Scenario: a card edited in place while its write is out is not lost
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I edit the english of "cat.es" in place to "kitty"
    And time passes
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | seen |
      | cat.es | kitty   | 1    |

  Scenario: a conflict has the last edit and the row before the first one
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 7    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And time passes
    Then status should have 0 pending
    And the conflict for "cat.es" should hold
      | side   | english | translation | seen |
      | base   | cat     | gato        | 0    |
      | edited | cat     | gato        | 2    |
      | remote | cat     | gato        | 7    |

  Scenario: the edit after a refused one is sent in its turn
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "no"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And the remote stops rejecting "cat.es"
    And time passes
    Then status should have 0 rejected
    And the remote push should have been attempted 2 times
    And the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 0    |
    When time passes
    Then status should have 0 pending
    And remote should have
      | id     | seen |
      | cat.es | 2    |

  Scenario: the edit after a refused one is refused too
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "no"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And time passes
    And time passes
    Then status should have 0 pending
    And status should have rejection
      | kind          | id     | base | edited | message |
      | update failed | cat.es | 0    | 2      | no      |
    And the screen should show "cat.es cat gato 0"

  Scenario: the edit after a failed push is sent in its turn
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote fails the batch with "quota" after "cat.es"
    And the remote rejects "cat.es" with "no"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And the remote stops rejecting "cat.es"
    And time passes
    Then the remote push should have been attempted 2 times
    And status should have 0 rejected

  Scenario: after an outage the writes of a card go one after the other
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And the remote push recovers
    And tick is called
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And I restart the app
    And I open the "Spanish" deck
    Then status should have 1 pending
    And the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 0    |
    When time passes
    And tick is called
    And time passes
    And tick is called
    And time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And remote should have
      | id     | seen |
      | cat.es | 2    |

  # `retry` is an answer: the row is free again. Nothing goes at once, or a remote
  # that always answers so would be asked without end.

  Scenario: after a retry the last edit goes at the next heartbeat
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is transient from "cat.es"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And time passes
    Then the remote push should have been attempted 1 time
    And status should have 1 pending
    When tick is called
    And time passes
    Then the remote push should have been attempted 2 times
    When the remote is transient from "no card"
    And tick is called
    Then the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 0    |
    When time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And the remote push should have been attempted 3 times
    And remote should have
      | id     | seen | version |
      | cat.es | 2    | 2       |

  Scenario: an edit after a retry takes the place of the one that came back
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is transient from "cat.es"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And time passes
    And the remote is transient from "no card"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    Then the remote push should have been attempted 2 times
    And the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 0    |
    When time passes
    Then status should have 0 pending
    And remote should have
      | id     | seen | version |
      | cat.es | 2    | 2       |

  Scenario: a remove that waited goes alone after a retry
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is transient from "cat.es"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I remove "cat.es"
    And time passes
    Then the remote push should have been attempted 1 time
    When the remote is transient from "no card"
    And tick is called
    Then the push of "cat.es" should start from
      | id     | seen |
      | cat.es | 0    |
    When time passes
    Then status should have 0 pending
    And remote should not have "cat.es"
    And the remote push should have been attempted 2 times

  # The remote can have saved a write that it did not answer.

  Scenario: a new card removed after a retry is removed on the remote too
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is transient from "rain.es"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the remote is transient from "no card"
    And I remove "rain.es"
    And time passes
    And tick is called
    And time passes
    Then status should have 0 pending
    And remote should not have "rain.es"

  Scenario: the write of another card does not wait
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 5    |
    Then the remote push should have been attempted 2 times
    When time passes
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | seen |
      | cat.es | 2    |
      | dog.es | 5    |

  Scenario: a new card removed while its write is out leaves the remote
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I remove "rain.es"
    Then the remote push should have been attempted 1 time
    And the screen should show "cat.es cat gato 0"
    When time passes
    Then the push of "rain.es" should start from
      | id      | seen |
      | rain.es | 0    |
    When time passes
    Then status should have 0 pending
    And remote should not have "rain.es"

  Scenario: a refused new card that was removed has nothing to send
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote rejects "rain.es" with "no"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I remove "rain.es"
    And time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And the remote push should have been attempted 1 time

  # Storage answers with what it had when it was asked.

  Scenario: a refused new card does not come back from a read asked before
    When the remote rejects "rain.es" with "no"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | dog.es  | spanish | dog     | perro       | 1    |
    And I go "offline"
    And the reads of local storage are held
    And I open the "Spanish" deck
    And the next 1 reads of local storage answer
    And time passes
    And the reads of local storage answer
    Then the screen should show "dog.es dog perro 1"
    And the screen should not show "rain.es rain lluvia 0"

  Scenario: a card written again while its remove is out comes back as a new one
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I remove "cat.es"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    And the subscription removes "cat.es"
    Then the screen should show "cat.es cat gato 4"
    And status should have 0 rejected
    When time passes
    Then the push of "cat.es" should have no base
    When time passes
    Then status should have 0 pending
    And remote should have
      | id     | seen |
      | cat.es | 4    |

  Scenario: a refresh while a write waits keeps both edits
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 1    |
    And the subscription changes
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 1       |
    Then the screen should show "cat.es Cat el gato 1"
    And status should have 0 rejected

  Scenario: a clear forgets the write that waits
    When the app merges by member and ignores "version"
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    And I clear the store
    And time passes
    And time passes
    Then status should have 0 pending
    And the remote push should have been attempted 1 time
    And remote should have
      | id     | seen |
      | cat.es | 1    |

  # Member by member. Without a `merge` of its own, an app gets this one: a
  # member the person did not edit takes the remote value, and an edit stands
  # while the remote did not change the same member.

  Scenario: a refresh keeps a pending edit of another member
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | Cat     | gato        | 4    |
    Then status should have 1 pending
    And status should have 0 rejected
    And the screen should show "cat.es Cat el gato 4"
    When I go "online"
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | Cat     | el gato     | 4    |

  Scenario: an edit restored after a restart shows each rebase
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I close the deck
    And I restart the app
    And I open the "Spanish" deck
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 5    |
    Then status should have 1 pending
    And the screen should show "cat.es cat el gato 5"

  Scenario: a refresh equal to the base keeps a pending edit
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    Then status should have 1 pending
    And status should have 0 rejected

  # One member both sides changed is enough: the remote row wins whole, and
  # the record holds the three versions as they were.

  Scenario: the same member changed on both sides is a conflict
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | Cat     | la gata     | 4    |
    Then status should have 0 pending
    And the screen should show "cat.es Cat la gata 4"
    And the conflict for "cat.es" should hold
      | side   | english | translation | seen |
      | base   | cat     | gato        | 0    |
      | edited | cat     | el gato     | 0    |
      | remote | Cat     | la gata     | 4    |

  Scenario: the same value written on both sides is no conflict
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    Then status should have 1 pending
    And status should have 0 rejected
    And the screen should show "cat.es cat el gato 4"

  Scenario: a pending create and a pending remove stand after a refresh
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I remove "cat.es"
    And the subscription changes
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | la lluvia   | 2    |
      | cat.es  | spanish | cat     | gato        | 2    |
    Then status should have 2 pending
    And status should have 0 rejected
    And I should see "fresh" loaded with data
      | id      | english | translation | seen |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |

  # `ignore` names what the remote computes. An edit of it never counts.

  Scenario: an ignored member takes the remote value and never conflicts
    When the app merges by member and ignores "seen"
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 1    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 7    |
    Then status should have 1 pending
    And status should have 0 rejected
    And the screen should show "cat.es cat el gato 7"

  # Edited in place, the row is its own base: what it was before is gone, so
  # nothing can tell the edit from the rest. It is recorded, never dropped.

  Scenario: a card edited in place is never lost without a record
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I edit the english of "cat.es" in place to "kitty"
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    Then status should have 0 pending
    And the conflict for "cat.es" should hold
      | side   | english | translation | seen |
      | base   | kitty   | gato        | 0    |
      | edited | kitty   | gato        | 0    |
      | remote | cat     | gato        | 4    |

  Scenario: a deletion leaves a conflict with no remote row
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription removes "cat.es"
    Then the conflict for "cat.es" should hold
      | side   | english | translation | seen |
      | base   | cat     | gato        | 0    |
      | edited | cat     | el gato     | 0    |

  Scenario: a conflict stored without its remote row comes back
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | la gata     | 0    |
    And the stored rejection for "cat.es" has no remote
    And I restart the app
    Then the conflict for "cat.es" should hold
      | side   | english | translation | seen |
      | base   | cat     | gato        | 0    |
      | edited | cat     | el gato     | 0    |

  Scenario: one rejected write does not affect the others
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    And the remote rejects "cat.es" with "forbidden"
    And I go "online"
    And time passes
    Then status should have 0 pending
    And status should have rejection
      | kind          | id     | base | edited | message   |
      | update failed | cat.es | 0    | 1      | forbidden |
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 1    |

  Scenario: a batch failure rejects the remaining writes
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the remote fails the batch with "batch rejected" after "cat.es"
    And I go "online"
    And time passes
    Then status should have 0 pending
    And status rejections should be in order
      | id      |
      | dog.es  |
      | rain.es |
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
      | dog.es | dog     | perro       | 0    |
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  # Ordering is what an app iterates: a cascade is refused cause-first, so
  # working down the list retries the cause before the consequence.

  Scenario: rejections are listed in outbox order whatever order replies arrive
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 1    |
    And the remote rejects "dog.es" with "second"
    And the remote rejects "cat.es" with "first"
    And the remote replies out of order
    And I go "online"
    And time passes
    Then status rejections should be in order
      | id     |
      | cat.es |
      | dog.es |

  # The same order holds for a refusal the server never sent: an inbound
  # remove refuses the write it lands on, and that refusal belongs where the
  # write was queued, not where the news arrived.

  Scenario: a rejection from an inbound remove keeps its place in the order
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | rain.es | spanish | rain    | lluvia      | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
    And the subscription removes "rain.es"
    And the subscription removes "dog.es"
    Then status should have 2 rejected
    When the remote rejects "cat.es" with "forbidden"
    And I go "online"
    And time passes
    Then status rejections should be in order
      | id      |
      | cat.es  |
      | rain.es |
      | dog.es  |

  Scenario: a batch stops at the first transient and keeps what was answered
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the remote is transient from "dog.es"
    And I go "online"
    And time passes
    Then status should have 2 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
    When the remote push recovers
    And 35 seconds pass
    And tick is called
    And time passes
    Then status should have 0 pending

  # `retry` ends the push: the transport gave up, so every operation it did
  # not answer goes back to pending, and the next push owns them. A
  # per-operation reply that arrives after that speaks for a push that is
  # over, and must not settle a write that is queued again.

  Scenario: a reply arriving after a transient is ignored
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 1    |
    And the remote rejects "cat.es" with "forbidden"
    And the remote is transient from "dog.es"
    And the remote replies out of order
    And I go "online"
    And time passes
    Then status should have 2 pending
    And status should have 0 rejected
    When the remote push recovers
    And the remote stops rejecting "cat.es"
    And 35 seconds pass
    And tick is called
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
      | dog.es | dog     | perro       | 1    |

  # A store described by outcomes issues one operation at a time, each
  # waiting for its answer. That is what lets a batch stop at the first
  # `Transient` with nothing further sent, and it keeps a cascade in the
  # order the outbox holds it. Here it is visible as a step per round trip:
  # three writes take three of them, where a store that hands the whole batch
  # to a channel would settle them all in one.

  Scenario: an outcome store issues one write at a time
    When the app describes its backend by outcomes
    And I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
      | rain.es | spanish | rain    | lluvia      | 1    |
    And I go "online"
    And time passes
    Then status should have 2 pending
    When time passes
    Then status should have 1 pending
    When time passes
    Then status should have 0 pending
    And remote should have
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 1    |
      | dog.es  | dog     | perro       | 1    |
      | rain.es | rain    | lluvia      | 1    |

  # The error of a view reaches the code that made the change, at its end: the
  # write is in the outbox, and the answer is complete.

  Scenario: a view that throws does not lose a write
    When I open the "Spanish" deck
    And time passes
    And a view of the "Spanish" deck throws when I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then status should have 1 pending
    When a view of the "Spanish" deck throws when I remove "cat.es"
    Then status should have 2 pending
    When time passes
    Then status should have 0 pending
    And remote should not have "cat.es"
    And remote should have
      | id      | english | translation | seen |
      | rain.es | rain    | lluvia      | 0    |

  Scenario: a view that throws does not stop the writes after it
    When the app describes its backend by outcomes
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
      | rain.es | spanish | rain    | lluvia      | 1    |
    And I go "online"
    And a view of the "Spanish" deck throws when the remote answers
    And time passes
    And time passes
    Then status should have 0 pending
    And remote should have
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 1    |
      | dog.es  | dog     | perro       | 1    |
      | rain.es | rain    | lluvia      | 1    |

  Scenario: a view that throws does not block a write in conflict
    When I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | Cat     | gato        | 0    | 7       |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And a view of the "Spanish" deck throws when the remote answers
    And 35 seconds pass
    And tick is called
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | Cat     | gato        | 1    |

  Scenario: a view that throws does not stop a message of the subscription
    When I open the "Spanish" deck
    And time passes
    And a view of the "Spanish" deck throws when the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 1    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
      | dog.es | dog     | perro       | 1    |

  Scenario: a view that throws does not stop a clear
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And a view of the "Spanish" deck throws when I clear the store
    Then local storage should be empty
    And the clear should be over
    When I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I restart the app
    Then status should have 1 pending

  Scenario: a refresh runs a view of the deck once
    When I open the "Spanish" deck
    And time passes
    And 35 seconds pass
    And tick is called
    And I count the runs of a view of the "Spanish" deck
    And time passes
    Then the view should have run 2 times

  Scenario: pending writes survive a restart
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I restart the app
    Then status should have 1 pending
    When I go "online"
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |

  # Rule 17. A store may use the binding while its own constructor is still
  # running: `connect` hands it one that already works and takes its source
  # back in the same breath, so there is no moment at which either half
  # exists unconnected. This store replays its outbox into the engine during
  # construction and then answers finds by reading those same rows back —
  # under a two-phase design, where the binding arrives afterwards, it would
  # have had nothing to place and nothing to find. The store this package
  # ships cannot make the point: its replay comes back from the kv a
  # microtask later.

  Scenario: a store can use the binding during construction
    When the store replays its outbox during construction
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
      | dog.es | spanish | dog     | perro       | 0    |
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 9    |

  Scenario: remove a card while online
    When I open the "Spanish" deck
    And time passes
    When I remove "cat.es"
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
    And local query "Spanish" should have ids
      | id     |
      | dog.es |
    And time passes
    Then remote should not have "cat.es"
    And local should not have "cat.es"

  Scenario: an upserted card joins matching open queries immediately
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then I should see "fresh" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |
    And local query "Spanish" should have ids
      | id      |
      | cat.es  |
      | dog.es  |
      | rain.es |

  Scenario: a failed write reverts to remote truth and can be discarded
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen | version |
      | cat.es | spanish | cat     | gato        | 9    | 5       |
    And time passes
    Then status should have 0 pending
    And status should have rejection
      | kind          | id     | base | edited | message                      |
      | update failed | cat.es | 0    | 9      | version conflict on "cat.es" |
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When I discard the rejection for "cat.es"
    Then status should have 0 rejected

  Scenario: a rejected write can be retried or discarded
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    Then status should have rejection
      | kind          | id     | base | edited | message   |
      | update failed | cat.es | 0    | 9      | forbidden |
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When the remote rejects "dog.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 7    |
    And time passes
    Then status should have 2 rejected
    When the remote stops rejecting "cat.es"
    And I retry the rejection for "cat.es"
    And I discard the rejection for "dog.es"
    And time passes
    Then status should have 0 rejected
    And status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 9    |
      | dog.es | dog     | perro       | 0    |

  Scenario: writing again clears an existing rejection
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    Then status should have 1 rejected
    When the remote stops rejecting "cat.es"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    Then status should have 0 rejected

  # A refusal is the rules saying no: the same write can pass once they
  # change, so `retry` sends it again. An invalid write is a fault in what the
  # client sent: it fails each time, so `retry` keeps the record and sends
  # nothing. Only `discard` settles it.

  Scenario: a rejection is refused unless the remote says invalid
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | dog.es  | spanish | dog     | perro       | 1    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the remote rejects "cat.es" with "forbidden"
    And the remote fails the batch with "batch rejected" after "dog.es"
    And I go "online"
    And time passes
    Then the rejection for "cat.es" should be "refused"
    And the rejection for "rain.es" should be "refused"

  Scenario: an invalid write cannot be retried
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" as invalid with "bad deck"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    Then status should have rejection
      | kind          | id     | base | edited | message  |
      | update failed | cat.es | 0    | 9      | bad deck |
    And the rejection for "cat.es" should be "invalid"
    When the remote stops rejecting "cat.es"
    And I retry the rejection for "cat.es"
    And time passes
    Then status should have 1 rejected
    And status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    When I discard the rejection for "cat.es"
    Then status should have 0 rejected

  Scenario: an invalid remove is recorded as invalid
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" as invalid with "unknown card"
    And I remove "cat.es"
    And time passes
    Then status should have rejection
      | kind          | id     | base | edited | message      |
      | remove failed | cat.es | 0    |        | unknown card |
    And the rejection for "cat.es" should be "invalid"

  Scenario: an outcome store says a write is invalid
    When the app describes its backend by outcomes
    And I upsert
      | id     | deck | english | translation | seen |
      | cat.es |      | cat     | gato        | 4    |
    And time passes
    Then the rejection for "cat.es" should be "invalid"

  # A remove that waits meets a newer card. The remove stands, so the card stays
  # off the screen. If the remote refuses, the card comes back as the remote has
  # it. The rejection keeps the card that the person removed.

  Scenario: a remove that waits after a conflict does not show its card
    When I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And I remove "cat.es"
    And time passes
    Then status should have 1 pending
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |

  Scenario: a remove refused after a conflict brings back the card of the remote
    When I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And I remove "cat.es"
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And tick is called
    And time passes
    Then the screen should show "cat.es cat el gato 5"
    And status should have rejection
      | kind          | id     | base | edited | message   |
      | remove failed | cat.es | 0    |        | forbidden |

  Scenario: a remove refused after a refresh brings back the card of the remote
    When I open the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I remove "cat.es"
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And 35 seconds pass
    And tick is called
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
    When the remote rejects "cat.es" with "forbidden"
    And the remote push recovers
    And tick is called
    And time passes
    Then the screen should show "cat.es cat el gato 5"
    And status should have rejection
      | kind          | id     | base | edited | message   |
      | remove failed | cat.es | 0    |        | forbidden |

  # The reads fail, so only the stored write knows the card of the remote.

  Scenario: a remove refused after a restart brings back the card of the remote
    When I open the "Spanish" deck
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And I remove "cat.es"
    And time passes
    And I go "offline"
    And I close the deck
    And I restart the app
    And I open the "Spanish" deck
    And the remote is failing with "boom"
    And the remote rejects "cat.es" with "forbidden"
    And I go "online"
    And time passes
    Then the screen should show "cat.es cat el gato 5"
    And status should have rejection
      | kind          | id     | base | edited | message   |
      | remove failed | cat.es | 0    |        | forbidden |

  # Paul edits a card while Alice removes it. Alice takes her remove back, with
  # the card as she had it. She changed nothing, so the edit of Paul stays.

  Scenario: a remove taken back keeps what another person changed meanwhile
    Given the app merges by member and ignores "version"
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I remove "cat.es"
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then the screen should show "cat.es cat el gato 0"
    When I go "online"
    And time passes
    Then status should have 0 pending
    And remote should have
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |

  # Each operation says which card it started from, so a remote can compare the
  # version and see what the person changed. A new card started from nothing.

  Scenario: a push says what each write started from
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | cat.es  | spanish | cat     | el gato     | 0    |
    And I remove "dog.es"
    Then the push of "rain.es" should have no base
    And the push of "cat.es" should start from
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And the push of "dog.es" should start from
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 0    |

  Scenario: a write that waits starts from the card that the remote said last
    When the app gives no merge
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I remove "dog.es"
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
      | dog.es | spanish | dog     | perro       | 5    |
    And I go "online"
    Then the push of "cat.es" should start from
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    And the push of "dog.es" should start from
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 5    |

  Scenario: a write sent after a restart says what it started from
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I remove "dog.es"
    And I restart the app
    And I go "online"
    Then the push of "cat.es" should start from
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And the push of "dog.es" should start from
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 0    |

  # The remote has a newer card. It says so one time, and the next push starts
  # from that card.

  Scenario: a remote that checks versions takes a remove after one conflict
    When the app gives no merge
    And the remote checks the version that a write started from
    And I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 5    |
    And I remove "cat.es"
    And time passes
    Then status should have 1 pending
    When tick is called
    And time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And remote should not have "cat.es"
    And the remote push should have been attempted 2 times

  # `push` gets copies. What a remote writes into them stays with it.

  Scenario: a remote cannot change the store through the base of a push
    When I open the "Spanish" deck
    And time passes
    And the remote writes into the base of a push
    And the remote rejects "cat.es" with "forbidden"
    And the remote rejects "dog.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I remove "dog.es"
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # A rejection is what was refused. The card moves on; the record does not.

  Scenario: a rejection keeps what was refused, not what happened after
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    Then status should have rejection
      | kind          | id     | base | edited | message   |
      | update failed | cat.es | 0    | 9      | forbidden |
    When the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    Then status should have rejection
      | kind          | id     | base | edited | message   |
      | update failed | cat.es | 0    | 9      | forbidden |

  # Retrying does not hand the record back: what goes into play is a copy, so
  # the row can move on again without rewriting the history the app holds.

  Scenario: a retried rejection is not the row it puts back in play
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    Then status should have 1 rejected
    When I go "offline"
    And I retry the rejection for "cat.es"
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | CAT     | gato        | 4    |
    Then the retried rejection should still show english "cat"

  # A view redraws on the list itself. It must never meet a half made one.

  Scenario: a view of the rejections never sees a list half made
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 1    |
    And the merge rejects remote values
    And I watch the rejections
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 2    |
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 2    |
    Then status rejections should be in order
      | id     |
      | cat.es |
      | dog.es |
    When I discard the rejection for "cat.es"
    Then every list of rejections seen should be whole

  # A rejection holds work the person has not decided about yet. It outlives
  # the process like the outbox does, until `retry` or `discard` settles it.

  Scenario: rejections survive a restart in their order
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 1    |
    And the remote rejects "dog.es" with "second"
    And the remote rejects "cat.es" with "first"
    And the remote replies out of order
    And I go "online"
    And time passes
    And I restart the app
    Then status rejections should be in order
      | id     |
      | cat.es |
      | dog.es |
    And status should have rejection
      | kind          | id     | base | edited | message |
      | update failed | cat.es | 0    | 1      | first   |
      | update failed | dog.es | 0    | 1      | second  |

  Scenario: a settled rejection stays settled after a restart
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And the remote rejects "dog.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
      | dog.es | spanish | dog     | perro       | 7    |
    And time passes
    Then status should have 2 rejected
    When the remote stops rejecting "cat.es"
    And I retry the rejection for "cat.es"
    And I discard the rejection for "dog.es"
    And time passes
    And I restart the app
    Then status should have 0 rejected

  Scenario: a restored rejection can still be retried
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    And I restart the app
    And the remote stops rejecting "cat.es"
    And I retry the rejection for "cat.es"
    And time passes
    Then status should have 0 rejected
    And status should have 0 pending
    And remote should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 9    |

  Scenario: a restored rejection keeps its kind
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" as invalid with "bad deck"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    And I restart the app
    Then the rejection for "cat.es" should be "invalid"
    When the remote stops rejecting "cat.es"
    And I retry the rejection for "cat.es"
    And time passes
    Then status should have 1 rejected

  # A rejection stored before kinds existed was a refusal, as every rejection
  # was then.

  Scenario: a rejection stored without a kind is restored as refused
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    And the stored rejection for "cat.es" has no kind
    And I restart the app
    Then the rejection for "cat.es" should be "refused"

  Scenario: the local purge spares rows a rejection names
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 9    |
    And time passes
    And I close the deck
    And 50 days pass
    And tick is called
    Then status should have 1 rejected
    And local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And local should not have "dog.es"

  Scenario: the local purge spares rows with pending writes
    When deck "Spanish" is in local db
    And I go "offline"
    And I open the "Spanish" deck
    And I close the deck
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And 50 days pass
    And tick is called
    Then status should have 1 pending
    And local should have
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |

  Scenario: moving a card updates matching queries in memory
    When deck "Spanish" is in local db
    And I open the "Spanglish" deck
    And time passes
    And I close the deck
    And I go "offline"
    When I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When I upsert
      | id     | deck      | english | translation | seen |
      | cat.es | spanglish | cat     | gato        | 1    |
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
    When I close the deck
    And I open the "Spanglish" deck
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |
    And local query "Spanish" should have ids
      | id     |
      | dog.es |
    And local query "Spanglish" should have ids
      | id     |
      | cat.es |

  Scenario: a new card joins matching queries stored locally
    When deck "Spanish" is in local db
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    Then status should have 0 pending
    When tick is called
    Then local query "Spanish" should have ids
      | id      |
      | cat.es  |
      | dog.es  |
      | rain.es |

  # A failure replaces the result only when there is no data to show.
  # Otherwise the current result stays visible and the message goes to
  # `onError`: some data beats an error in place of a list, and a list
  # blinking data to error to data is worse than either.
  #
  # Either way the query re-enters the refresh loop and the next tick past the
  # refresh window retries. A live source owns its own recovery instead (a
  # later delivery or `end`).

  Scenario: a failed find with nothing to show surfaces and retries
    When the remote is failing with "boom"
    And I open the "Spanish" deck
    And time passes
    Then I should see no data because failed with "boom"
    And onError should have received nothing
    When the remote recovers
    And 35 seconds pass
    And tick is called
    Then the remote fetch should have run 2 times
    When time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: a failed find leaves a local result standing
    When deck "Spanish" is in local db
    And the remote is failing with "boom"
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When time passes
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And onError should have received "boom" for "Spanish"
    When the remote recovers
    And 35 seconds pass
    And tick is called
    Then the remote fetch should have run 2 times
    When time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |


  Scenario: a failed refresh leaves an empty result standing
    When I open the "Klingon" deck
    And time passes
    Then I should see "fresh" loaded with no rows
    When the remote is failing with "boom"
    And 35 seconds pass
    And tick is called
    And time passes
    Then I should see "local" loaded with no rows
    And onError should have received "boom" for "Klingon"

  Scenario: a failed refresh leaves one card standing
    When I open one card from the "Spanish" deck
    And time passes
    Then I should see the "fresh" card
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    When the remote is failing with "boom"
    And 35 seconds pass
    And tick is called
    And time passes
    Then I should see the "local" card
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
    And onError should have received "boom" for "Spanish"

  Scenario: a failed find for one card with nothing to show surfaces
    When the remote is failing with "boom"
    And I open one card from the "Spanish" deck
    And time passes
    Then I should see no data because failed with "boom"

  # Live queries: the adaptor answers through `channel.live` and keeps the
  # result fresh itself. It registers its teardown with `channel.finally`
  # and calls `channel.end` when its source shuts down. The engine owns
  # late-callback suppression: anything a closed fetch says is ignored.

  Scenario: a live delivery updates the result without periodic refresh
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 0    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |
    And 35 seconds pass
    And tick is called
    And time passes
    Then the remote fetch should have run 1 time
    And I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |

  Scenario: a live source that ends re-enters periodic refresh
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    When the live source ends
    Then the source teardown should have run 1 time
    When the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And 35 seconds pass
    And tick is called
    And time passes
    Then the remote fetch should have run 2 times
    And I should see "fresh" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |

  Scenario: an unobserved live query keeps its source until memory eviction
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    And I close the deck
    And 3 minutes pass
    And tick is called
    Then the source teardown should have run 0 times
    When 3 minutes pass
    And tick is called
    Then the source teardown should have run 1 time
    And query "Spanish" should be dropped from memory
    When the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then query "Spanish" should be dropped from memory
    And the source teardown should have run 1 time

  Scenario: deliveries from an ended source are ignored
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    And the live source ends
    Then the source teardown should have run 1 time
    When the live source delivers
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the live source fails with "boom"
    And the live source ends
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And the source teardown should have run 1 time

  Scenario: a live source failure leaves the result standing
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    And the live source fails with "boom"
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And onError should have received "boom" for "Spanish"
    # The engine does not refetch a failed live query: recovery is the
    # source's job.
    When 35 seconds pass
    And tick is called
    Then the remote fetch should have run 1 time
    When the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 1    |

  Scenario: a late reply from a superseded fetch is ignored
    When I open the "Spanish" deck
    And time passes
    And 35 seconds pass
    And tick is called
    Then the remote fetch should have run 2 times
    When the superseded fetch delivers
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the superseded fetch fails with "boom"
    # Assert before the network flush: the replacement response must not be
    # able to repair a result a late callback corrupted.
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    When time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  # The screen does not take the late answer, but it refuses the edit. The edit
  # sent again must not start from itself: the next answer would take its place.

  Scenario: an edit that a late answer refused is sent again
    Given the app merges by member and ignores "version"
    When I open the "Spanish" deck
    And time passes
    And 35 seconds pass
    And tick is called
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | minino      | 0    |
    And 35 seconds pass
    And tick is called
    And the superseded fetch delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then status should have 1 rejected
    When I retry the rejection for "cat.es"
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the remote push recovers
    And tick is called
    Then remote should have
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | minino      | 0    |

  Scenario: going offline does not end a live query
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    And I go "offline"
    When the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
      | dog.es | spanish | dog     | perro       | 0    |
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 1    |
    And the source teardown should have run 0 times

  Scenario: a teardown registered after a synchronous end runs immediately
    When the live source ends during fetch
    And I open the "Spanish" deck
    Then the source teardown should have run 1 time

  Scenario: dispose tears down live sources and is safe to call twice
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    When I dispose the app
    And I dispose the app
    Then the source teardown should have run 1 time
    # A disposed fetch is closed: anything the source still says is ignored.
    When the live source delivers
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the live source fails with "boom"
    And the live source ends
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |
    And the source teardown should have run 1 time

  # A write that waits stands over each answer of local storage, as it does over
  # an answer of the remote. The record of a deck that nobody has open does not
  # know the write, and storage can hold the row of before it.

  Scenario: a new card shows in a deck stored before it
    When deck "Spanish" is in local db
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id      | english | translation | seen |
      | cat.es  | cat     | gato        | 0    |
      | dog.es  | dog     | perro       | 0    |
      | rain.es | rain    | lluvia      | 0    |
    And local query "Spanish" should have ids
      | id      |
      | cat.es  |
      | dog.es  |
      | rain.es |

  Scenario: a card that was moved does not show in the deck it left
    When deck "Spanish" is in local db
    And I go "offline"
    And I upsert
      | id     | deck   | english | translation | seen |
      | cat.es | french | cat     | gato        | 0    |
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |

  Scenario: an edit stands over the rows that a scan finds
    When deck "Spanish" is in local db
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And I restart the app
    And the query registry is empty
    And another tab stores
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And I open the "Spanish" deck
    Then I should see "partial" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 3    |

  Scenario: an edit stands over the answer of the index of the app
    When deck "Spanish" is in local db
    And the local store has an index
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And I restart the app
    And the query registry is empty
    And another tab stores
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And I open the "Spanish" deck
    Then I should see "local" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 3    |

  Scenario: an edit stands over a partial answer of the index of the app
    When deck "Spanish" is in local db
    And the local store has an index that certifies nothing
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And I restart the app
    And the query registry is empty
    And another tab stores
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And I open the "Spanish" deck
    Then I should see "partial" loaded with data
      | id     | english | translation | seen |
      | dog.es | dog     | perro       | 0    |
      | cat.es | cat     | gato        | 3    |

  # Clear, for a person who signs out. Nothing that the store held before its
  # end comes back: not from storage, not from memory, and not from an answer
  # that was on its way.

  Scenario: clear deletes everything
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "dog.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 3    |
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I clear the store
    Then the clear should be over
    And local storage should be empty
    And status should have 0 pending
    And status should have 0 rejected
    When I go "online"
    And time passes
    Then remote should not have "rain.es"

  # A claim only goes down with time. Clear is the exception: it takes the
  # answers back, so a view that is still open asks again.

  Scenario: clear takes back what the screen shows
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I clear the store
    Then I should see no data because offline
    When I go "online"
    And time passes
    Then I should see "fresh" loaded with data
      | id     | english | translation | seen |
      | cat.es | cat     | gato        | 0    |
      | dog.es | dog     | perro       | 0    |

  Scenario: clear closes a live source
    When the remote supports live queries
    And I open the "Spanish" deck
    And time passes
    And I close the deck
    And I clear the store
    Then the source teardown should have run 1 time
    And query "Spanish" should be dropped from memory
    When the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then local storage should be empty

  # The card that the screen had is gone, so it is no base for a new write.

  Scenario: a write after a clear knows nothing of the card before it
    When I open the "Spanish" deck
    And time passes
    And I close the deck
    And I clear the store
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And time passes
    Then status should have rejection
      | kind          | id     | base | edited | message   |
      | create failed | cat.es |      | 3      | forbidden |

  # A record of a fresh answer is not replaced by a weaker one. After a clear
  # there is no record, so the next answer is the strongest.

  Scenario: the first answer after a clear is recorded
    When the local store has an index
    And I restart the app
    And I open the "Spanish" deck
    And time passes
    And I close the deck
    And I clear the store
    And I go "offline"
    And another tab stores
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And I open the "Spanish" deck
    Then local query "Spanish" should have ids
      | id     |
      | cat.es |

  Scenario: an answer asked before a clear does not bring cards back
    When I open the "Spanish" deck
    And I close the deck
    And I clear the store
    And time passes
    Then local storage should be empty

  Scenario: a stored answer read before a clear does not come back
    When deck "Spanish" is in local db
    And I go "offline"
    And the reads of local storage are held
    And I clear the store
    And I open the "Spanish" deck
    And the reads of local storage answer
    Then I should see no data because offline
    And local storage should be empty

  Scenario: a late answer of the index of the app does not come back
    When deck "Spanish" is in local db
    And the local store has an index
    And I restart the app
    And the query registry is empty
    And I go "offline"
    And the answers of the index are held
    And I open the "Spanish" deck
    And I close the deck
    And I clear the store
    And the index answers
    Then local storage should be empty

  Scenario: the answer to a write does not bring a card back after a clear
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "dog.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
      | dog.es | spanish | dog     | perro       | 3    |
    And I close the deck
    And I clear the store
    And time passes
    Then local storage should be empty
    And status should have 0 pending
    And status should have 0 rejected

  # An outcome store sends one write at a time. The next one would go with the
  # session of the next person.

  Scenario: clear stops a batch between two writes
    When the app describes its backend by outcomes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    And I go "online"
    And I clear the store
    And time passes
    And time passes
    Then remote should not have "snow.es"

  # An edit takes the place of a write in the outbox. The batch that carried the
  # first version is still out, and it stops too.

  Scenario: a batch stays stopped when its write is edited before the clear
    When the app describes its backend by outcomes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    And I go "online"
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 1    |
      | snow.es | spanish | snow    | nieve       | 1    |
    And I go "online"
    And I clear the store
    And time passes
    And time passes
    And time passes
    Then remote should not have "snow.es"

  Scenario: clear is over when storage is empty
    When deck "Spanish" is in local db
    And the reads of local storage are held
    And I clear the store
    Then the clear should not be over
    When the reads of local storage answer
    Then the clear should be over
    And local storage should be empty

  Scenario: a write made while the store clears is lost too
    When deck "Spanish" is in local db
    And I go "offline"
    And the reads of local storage are held
    And I clear the store
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the reads of local storage answer
    Then status should have 0 pending
    And local storage should be empty

  Scenario: a write made between the ends of two clears is lost too
    When deck "Spanish" is in local db
    And I go "offline"
    And the reads of local storage are held
    And I clear the store
    And I clear the store
    And the next 4 reads of local storage answer
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the reads of local storage answer
    Then status should have 0 pending
    And local storage should be empty

  Scenario: a purge that started before the end of a clear brings no record back
    When deck "Spanish" is in local db
    And I go "offline"
    And the reads of local storage are held
    And I clear the store
    And tick is called
    And the reads of local storage answer
    And I open the "Spanish" deck
    Then I should see no data because offline

  Scenario: a clear at the start of the app sends no stored write
    When I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the reads of local storage are held
    And I restart the app
    And I go "online"
    And I clear the store
    And the reads of local storage answer
    Then remote should not have "rain.es"
    And status should have 0 pending

  # The old cards and writes can come back from storage after a restart, so the
  # app must hear it.

  Scenario: clear fails when storage keeps its entries
    When I open the "Spanish" deck
    And time passes
    And I close the deck
    And every transaction aborts
    And I clear the store
    Then the clear should have failed
    When transactions succeed again
    And I clear the store
    Then the clear should be over
    And local storage should be empty

  # The read of storage was asked for while the card was there.

  Scenario: a new card removed while storage is read does not come back
    When I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the reads of local storage are held
    And I open the "Spanish" deck
    And the next 1 reads of local storage answer
    And I remove "rain.es"
    And the reads of local storage answer
    Then the screen should not show "rain.es rain lluvia 0"

  # Some writes mean one thing together. The app says so with a transaction, and
  # no timing is needed for them to go together.

  Scenario: the writes of a transaction go in one push
    When I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the remote push should have been attempted 1 time
    And push 1 should have "rain.es, snow.es"

  Scenario: a transaction in a transaction is a part of it
    When I upsert in a transaction in a transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the remote push should have been attempted 1 time
    And push 1 should have "rain.es, snow.es"

  Scenario: the views hear a transaction once
    When I open the "Spanish" deck
    And time passes
    And I count the runs of a view of the "Spanish" deck
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the view should have run 2 times
    And the screen should show "rain.es rain lluvia 0"
    And the screen should show "snow.es snow nieve 0"

  Scenario: a read in a transaction sees the writes before it
    When I open the "Spanish" deck
    And time passes
    And I read the "Spanish" deck in a transaction after I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then that read should have "rain.es"

  Scenario: a deck that a transaction is the first to read has its writes
    When deck "Spanish" is in local db
    And I read the "Spanish" deck in a transaction after I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I open the "Spanish" deck
    Then the screen should show "rain.es rain lluvia 0"
    And the screen should show "cat.es cat gato 0"

  # "cat.es" has an older write that the remote did not answer. The store sends
  # one write at a time for each row, so the whole transaction waits.

  Scenario: a transaction waits for the older write of one of its rows
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 2    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then the remote push should have been attempted 1 time
    And status should have 2 pending
    When time passes
    Then push 2 should have "cat.es, rain.es"
    And the remote push should have been attempted 2 times

  Scenario: a write after a transaction that waits does not go before it
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 2    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I upsert
      | id      | deck    | english | translation | seen |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the remote push should have been attempted 1 time
    When time passes
    Then push 2 should have "cat.es, rain.es, snow.es"

  # The second one waits for the first. Its card "dog.es" was written before, so it
  # stands before the first in the outbox.

  Scenario: a transaction that waits behind another one is not split
    When I open the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | dog.es | spanish | dog     | perro       | 1    |
    And I go "online"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | cat.es  | spanish | cat     | gato        | 2    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | snow.es | spanish | snow    | nieve       | 0    |
      | dog.es  | spanish | dog     | perro       | 2    |
    Then the remote push should have been attempted 2 times
    When time passes
    And time passes
    Then push 3 should have "dog.es, cat.es, rain.es, snow.es"

  Scenario: two transactions that share a row go together
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 2    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 1    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then the remote push should have been attempted 1 time
    When time passes
    Then push 2 should have "cat.es, rain.es, snow.es"

  Scenario: a restart does not split a transaction
    When I open the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 2    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I restart the app
    Then push 2 should have "cat.es"
    When time passes
    And time passes
    Then push 3 should have "cat.es, rain.es"

  Scenario: a refused write does not take back the others of its transaction
    When the remote rejects "rain.es" with "no rain"
    And I upsert in one transaction
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
      | snow.es | spanish | snow    | nieve       | 0    |
    And time passes
    Then remote should have
      | id      | english | translation | seen |
      | snow.es | snow    | nieve       | 0    |
    And remote should not have "rain.es"
    And status should have 1 rejected

  Scenario: a transaction that throws changes nothing
    When I open the "Spanish" deck
    And time passes
    And a transaction throws after I upsert
      | id      | deck    | english | translation | seen |
      | cat.es  | spanish | cat     | gato        | 1    |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then the screen should show "cat.es cat gato 0"
    And the screen should not show "rain.es rain lluvia 0"
    And status should have 0 pending
    And the remote push should have been attempted 0 times
    When I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the screen should show "cat.es cat gato 0"
    And the screen should not show "rain.es rain lluvia 0"
    And status should have 0 pending

  # The remote moved "cat.es" after the first list. The second list does not have it,
  # but memory still has the old card.

  Scenario: a failed transaction adds no card to a list
    When I open the "Spanish" deck
    And time passes
    And the remote is updated with
      | id     | deck   | english | translation | seen |
      | cat.es | french | cat     | gato        | 0    |
    And I close the deck
    And I open the "Spanish" deck filtered by seen "0"
    And time passes
    And a transaction throws after I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    Then the screen should not show "cat.es cat gato 0"
    And the screen should not show "cat.es cat gato 1"

  Scenario: a card that a failed transaction removed is there again
    When I open the "Spanish" deck
    And time passes
    And a transaction throws after I remove "cat.es"
    Then the screen should show "cat.es cat gato 0"
    When I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the screen should show "cat.es cat gato 0"

  # The device has the card in storage, not in memory.

  Scenario: a failed transaction keeps a stored card that it never read
    When deck "Spanish" is in local db
    And I go "offline"
    And a transaction throws after I remove "cat.es"
    And I open the "Spanish" deck
    Then the screen should show "cat.es cat gato 0"

  Scenario: a failed transaction keeps the edit that waited before it
    When I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And a transaction throws after I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 1    |
      | snow.es | spanish | snow    | nieve       | 0    |
    Then status should have 1 pending
    When I go "online"
    And time passes
    Then remote should have
      | id      | english | translation | seen |
      | rain.es | rain    | lluvia      | 0    |
    And remote should not have "snow.es"

  Scenario: a failed transaction keeps the rejection that it tried again
    When the remote rejects "rain.es" with "no rain"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And a transaction throws after I retry the rejection for "rain.es"
    Then status should have 1 rejected
    And status should have 0 pending
    When I restart the app
    Then status should have 1 rejected
