Feature: Keep a deck whole on a device
  A person keeps a deck. The device then has every card of it, and answers any
  query in it with no network. One follow for each kept deck brings what
  changed. A store can keep a deck only when it is alone with its storage.

  Background:
    Given an "online" training app that can keep decks
    And a set of language cards on a remote
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
      | dog.es | spanish | dog     | perro       | 0    |
      | cat.fr | french  | cat     | chat        | 0    |
      | dog.fr | french  | dog     | chien       | 0    |

  # ==== What a kept deck answers

  # No stamp, no claim. Until the first one is stored, the deck is an ordinary
  # deck.

  Scenario: a deck claims nothing before its first stamp is stored
    When I keep the "Spanish" deck
    Then I should keep "Spanish" as "partial"
    When I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should be offline with no data

  Scenario: a follow that only says that it is live does not make a deck complete
    When the follow of "Spanish" is held
    And I keep the "Spanish" deck
    And the follow of "Spanish" says that it is live
    Then I should keep "Spanish" as "partial"
    When I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should be offline with no data

  Scenario: a query that nobody asked before is complete with no network
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" stops
    And I go "offline"
    And I open the "Spanish" deck filtered by seen "0"
    Then the "Spanish" deck should show "cat.es gato 0"
    And the "Spanish" deck should show "dog.es perro 0"
    And the "Spanish" deck should claim "local"

  Scenario: a kept deck with no card is complete
    When I keep the "Klingon" deck
    And time passes
    And the follow of "Klingon" stops
    And I go "offline"
    And I open the "Klingon" deck
    Then the "Klingon" deck should show no card
    And the "Klingon" deck should claim "local"

  # The record has the cards of the last answer. The deck has more.

  Scenario: an old answer does not hide a card that the follow brought
    When I open the "Spanish" deck
    And time passes
    And I close the "Spanish" deck
    And 6 minutes pass
    And I keep the "Spanish" deck
    And time passes
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And the follow of "Spanish" stops
    And I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "rain.es lluvia 0"
    And the "Spanish" deck should claim "local"

  # The deck was asked as any other until its first stamp. Then it answers by
  # itself.

  Scenario: an open deck is complete when its download ends
    When the follow of "Spanish" does not say that it is live
    And I go "offline"
    And I open the "Spanish" deck
    And I go "online"
    And I keep the "Spanish" deck
    And the follow of "Spanish" sends the whole deck
    Then the "Spanish" deck should claim "local"
    And the "Spanish" deck should show "cat.es gato 0"

  # An open follow can be far behind. Only "live" says that it is not.

  Scenario: a deck is not fresh before its follow is live
    When the follow of "Spanish" does not say that it is live
    And I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    Then the "Spanish" deck should claim "local"
    And I should keep "Spanish" as "local"
    When the follow of "Spanish" says that it is live
    Then the "Spanish" deck should claim "fresh"
    And I should keep "Spanish" as "fresh"

  # The device has the deck already, and nothing changed. The remote has no card
  # to send, so it only says that the device has all.

  Scenario: a deck with no change since its stamp is fresh
    When I keep the "Spanish" deck
    And time passes
    And I restart the app
    And I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should claim "local"
    When the follow of "Spanish" is held
    And I go "online"
    And 15 seconds pass
    And time passes
    Then the "Spanish" deck should claim "fresh"
    And the "Spanish" deck should show "cat.es gato 0"
    And I should keep "Spanish" as "fresh"

  Scenario: a deck stays fresh while its follow is live
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And 5 minutes pass
    Then the "Spanish" deck should claim "fresh"

  Scenario: a deck ages when its follow stops
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" stops
    And I go "offline"
    And 1 minutes pass
    Then the "Spanish" deck should claim "local"
    And the "Spanish" deck should show "cat.es gato 0"

  # A find that has no answer yet must get one. Closed before it, the screen would
  # wait for ever.

  Scenario: a deck that opens while its follow stops is answered
    When I keep the "Spanish" deck
    And time passes
    And the reads of local storage are held
    And I open the "Spanish" deck
    And the follow of "Spanish" stops
    And the reads of local storage answer
    Then the "Spanish" deck should show "cat.es gato 0"

  Scenario: a deck that opens after the word that its follow stops is answered
    When I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And the reads of local storage are held
    And I open the "French" deck
    And the follow of "Spanish" stops
    And I open the "Spanish" deck
    And the reads of local storage answer
    Then the "Spanish" deck should show "cat.es gato 0"

  Scenario: a failure of the follow is told and does not stop it
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" fails with "boom"
    Then I should have been told "boom"
    And the "Spanish" deck should claim "fresh"
    When the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 1    |
    And time passes
    Then the "Spanish" deck should show "cat.es gato 1"

  Scenario: a query in a followed deck does not ask the remote
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And 2 minutes pass
    Then the remote should have been asked for "Spanish" 0 times

  Scenario: a query in a kept deck asks the remote when no follow is open
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" stops
    And I open the "Spanish" deck
    Then the remote should have been asked for "Spanish" 1 time
    When time passes
    Then the "Spanish" deck should claim "fresh"

  # ==== What a follow changes

  # Nobody asks a live query again, so a lost change would stay lost.

  Scenario: a change that arrives while the cards are read is not lost
    When I keep the "Spanish" deck
    And time passes
    And the reads of local storage are held
    And I open the "Spanish" deck
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the remote removes "cat.es"
    And time passes
    And the reads of local storage answer
    Then the "Spanish" deck should show "rain.es lluvia 0"
    And the "Spanish" deck should not show "cat.es"

  # A whole answer lists the cards that the remote has. A new card of the person
  # is not one of them yet.

  Scenario: a whole answer leaves a card that waits to be created
    When I keep the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the follow of "Spanish" sends the whole deck
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "rain.es lluvia 0"
    And status should have 1 pending
    And status should have 0 rejected

  Scenario: a card that a whole answer does not list has left
    When I keep the "Spanish" deck
    And time passes
    And the remote removes "cat.es"
    And the follow of "Spanish" sends the whole deck
    Then local should not have "cat.es"
    And local should have "dog.es perro 0"

  # "Left this deck" is not "deleted".

  Scenario: a card that leaves one kept deck stays in the other
    When the card "cat.es" is also in the "French" deck
    And I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And the card "cat.es" leaves the "Spanish" deck
    And time passes
    Then local should have "cat.es gato 0"
    When the card "cat.es" leaves the "French" deck
    And time passes
    Then local should not have "cat.es"

  Scenario: a stored answer still names a card that another kept deck has
    When the card "cat.es" is also in the "French" deck
    And I open all cards seen "0"
    And time passes
    And I close all cards
    And 6 minutes pass
    And I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And the follow of "Spanish" removes "cat.es"
    And I go "offline"
    And I open all cards seen "0"
    Then all cards should show "cat.es gato 0"
    And all cards should claim "local"

  # A stamp never covers a card that storage lost.

  Scenario: a lost write of storage is asked again
    When I keep the "Spanish" deck
    And time passes
    And every transaction aborts
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And transactions succeed again
    Then the stored stamp of "Spanish" should not cover "rain.es"
    And I should keep "Spanish" as "local"
    When I go "offline"
    And I go "online"
    And 1 minutes pass
    And time passes
    Then local should have "rain.es lluvia 0"

  # The transaction that put the new card in its deck was lost. The stamp after it
  # covers the card, so the follow does not send it again.

  Scenario: a new card whose answer was not stored is stored with its follow
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" is held
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And every transaction aborts
    And time passes
    And transactions succeed again
    And the follow of "Spanish" is no longer held
    And the remote rejects "rain.es" with "it exists"
    And I restart the app
    And time passes
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "rain.es lluvia 0"

  Scenario: a card that left while a release was lost leaves with the whole deck
    When I keep the "Spanish" deck
    And time passes
    And the next transaction aborts
    And I release the "Spanish" deck
    And the remote removes "cat.es"
    And I keep the "Spanish" deck
    And time passes
    And I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the "Spanish" deck should not show "cat.es"
    And the "Spanish" deck should claim "local"

  Scenario: a deck is not complete after the browser closed the database
    When I keep the "Spanish" deck
    And time passes
    And the browser closes the database
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then I should keep "Spanish" as "partial"
    When I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should be offline with no data

  # The deck is still what its stamp says. The lost card is not a part of it.

  Scenario: a deck is complete after a lost write of storage
    When I keep the "Spanish" deck
    And time passes
    And every transaction aborts
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And transactions succeed again
    And I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should claim "local"
    And the "Spanish" deck should show "cat.es gato 0"
    And I should keep "Spanish" as "local"

  # One batch at a time. If not, the stamp of the second covers what the first
  # lost.

  Scenario: a second batch does not cover the loss of the first
    When I keep the "Spanish" deck
    And time passes
    And the next transaction aborts
    And the follow of "Spanish" delivers at once "rain.es" and "snow.es"
    Then the stored stamp of "Spanish" should not cover "rain.es"

  # Changes with no stamp before them prove nothing.

  Scenario: changes before the whole deck do not make it complete
    When the follow of "Spanish" is held
    And I open the "Spanish" deck
    And time passes
    And I keep the "Spanish" deck
    And the follow of "Spanish" sends only changes
    Then I should keep "Spanish" as "partial"
    And the follow teardown of "Spanish" should have run 1 time
    And I should have been told that "Spanish" must be sent whole first
    When 5 minutes pass
    Then the follow of "Spanish" should have opened 1 time

  # Storage that fails each time does not download the deck at each heartbeat.

  Scenario: full storage does not download a deck again and again
    When every transaction aborts
    And I keep the "Spanish" deck
    And time passes
    And 5 minutes pass
    Then the follow of "Spanish" should have opened 1 time
    When transactions succeed again
    And I keep the "Spanish" deck
    And time passes
    Then the follow of "Spanish" should have opened 2 times
    And I should keep "Spanish" as "fresh"

  # ==== An old card under a new stamp

  # An answer asked before a delivery does not speak for the cards that the
  # delivery brought. The follow never sends them again.

  Scenario: an old answer does not put back an old card
    When I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    Then all cards should show "cat.es el gato 0"
    And local should have "cat.es el gato 0"

  Scenario: an answer asked after a delivery shows and is not written
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" stops
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | un gato     | 0    |
    And I open all cards seen "0"
    And time passes
    Then all cards should show "cat.es un gato 0"
    And local should have "cat.es el gato 0"

  # A live source answers many times. Only the answer on its way is old.

  Scenario: a live list follows its own source after a delivery
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    And the follow of "Spanish" is held
    And the live source delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | un gato     | 0    |
    Then all cards should show "cat.es un gato 0"

  # Its first answer was asked before the delivery and is newer. The source does
  # not send it two times.

  Scenario: a live list whose answer was replaced by a delivery is asked again
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And an older change of the follow of "Spanish" arrives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    Then all cards should show "cat.es el gato 0"
    When 1 minutes pass
    And time passes
    Then all cards should show "cat.es gato 0"

  # Storage takes the cards of a kept deck from its follow. A delivery through
  # `receive` has no place in that order, and goes to the screen only.

  Scenario: a late delivery does not change a stored card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I open all cards seen "0"
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    Then local should have "cat.es el gato 0"
    When the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then the "Spanish" deck should show "cat.es el gato 0"

  # Each change of the follow waits for storage. The answer of the list came after
  # them and must not go first.

  Scenario: an answer that comes after a removal does not go before it
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And the reads of local storage are held
    And an older change of the follow of "Spanish" arrives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" removes "cat.es"
    And the remote removes "cat.es"
    And I open all cards seen "0"
    And time passes
    And the reads of local storage answer
    Then all cards should show "dog.es perro 0"
    And all cards should not show "cat.es"

  Scenario: a delivery shows while no follow is open
    When I keep the "Spanish" deck
    And time passes
    And the remote supports live queries
    And I open all cards seen "0"
    And time passes
    And the follow of "Spanish" stops
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then all cards should show "cat.es el gato 0"
    And local should have "cat.es gato 0"

  # The answer to a write does not go over a card that the follow brought
  # meanwhile.

  Scenario: the answer to a write comes after a newer card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 3    |
    And time passes
    Then status should have 0 pending
    And the "Spanish" deck should show "cat.es el gato 3"
    And local should have "cat.es el gato 3"

  # Sent after the delivery, so its answer is the newer word.

  Scenario: the answer to a write sent after a delivery is stored
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" is held
    And the remote push recovers
    And 15 seconds pass
    And time passes
    Then status should have 0 pending
    And local should have "cat.es el gato 3"

  # The word of the follow has my edit in it, and the edit that Alice made over
  # it.

  Scenario: an edit that another person changed before its answer does not stay
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I set seen of "cat.es" to "1"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 0    |
    And time passes
    Then status should have 0 pending
    And the "Spanish" deck should show "cat.es gato 0"

  # ==== A card that leaves its deck, and the other queries

  # A follow speaks for its deck. A query of no deck is answered by its own
  # source, so it keeps a card that only left the deck. It is live: if it lost the
  # card, nobody would bring it back.

  Scenario: a card that moves out stays in a live list, new card first
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | klingon | cat     | gato        | 0    |
    And the follow of "Spanish" removes "cat.es"
    And 5 minutes pass
    Then all cards should show "cat.es gato 0"
    And all cards should claim "fresh"
    And the "Spanish" deck should not show "cat.es"

  Scenario: a card that moves out stays in a live list, left first
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And the follow of "Spanish" removes "cat.es"
    Then all cards should show "cat.es gato 0"
    And the "Spanish" deck should not show "cat.es"
    When the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | klingon | cat     | el gato     | 0    |
    Then all cards should show "cat.es el gato 0"
    And the "Spanish" deck should not show "cat.es"

  # Such a card is an ordinary card again, in storage too. Its list has a record
  # that names it, and would say "local" without it.

  Scenario: a card that moved out is still in its list after a restart
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the subscription changes
      | id     | deck    | english | translation | seen |
      | cat.es | klingon | cat     | el gato     | 0    |
    And the follow of "Spanish" removes "cat.es"
    And I go "offline"
    And I restart the app
    And I open all cards seen "0"
    Then all cards should show "cat.es el gato 0"
    And all cards should claim "local"

  Scenario: a card that no open query shows is deleted when it leaves
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" removes "cat.es"
    Then local should not have "cat.es"

  # Each source says that the card is deleted, in any order.

  Scenario: a deleted card leaves the deck and the live list
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And the subscription removes "cat.es"
    And the follow of "Spanish" removes "cat.es"
    Then all cards should not show "cat.es"
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  # Only the follow of a deck says that a card left it.

  Scenario: a removal from another source leaves the card in its deck
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And the subscription removes "cat.es"
    Then all cards should not show "cat.es"
    And the "Spanish" deck should show "cat.es gato 0"
    And local should have "cat.es gato 0"

  Scenario: a removal from another source is no conflict for an edit in a kept deck
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I set seen of "cat.es" to "3"
    And the subscription removes "cat.es"
    Then status should have 1 pending
    And status should have 0 rejected
    And the "Spanish" deck should show "cat.es gato 3"

  # ==== What the person writes

  # Storage has what the remote said, never an edit. The edit waits in the outbox,
  # and stands over each answer.

  Scenario: an edit with no network stands over the kept deck after a restart
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I go "offline"
    And I set seen of "cat.es" to "3"
    Then local should have "cat.es gato 0"
    When I restart the app
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "cat.es gato 3"
    And status should have 1 pending

  Scenario: an edit does not go to storage with the answer of another list
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I open all cards seen "0"
    And time passes
    Then all cards should show "cat.es el gato 0"
    And local should have "cat.es gato 0"

  # The cards are written, and their stamp is not read back yet.

  Scenario: an edit made while the deck is stored does not go to storage
    When I open the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I keep the "Spanish" deck
    And the reads of local storage are held
    And time passes
    And I set seen of "cat.es" to "3"
    And the reads of local storage answer
    Then local should have "cat.es gato 0"
    And the "Spanish" deck should show "cat.es gato 3"

  Scenario: a remove with no network leaves the stored card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I go "offline"
    And I remove "cat.es"
    Then the "Spanish" deck should not show "cat.es"
    And local should have "cat.es gato 0"

  Scenario: a card that waits to be removed does not come back with its follow
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I remove "cat.es"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then the "Spanish" deck should not show "cat.es"
    And status should have 1 pending

  # Most cards of a kept deck are not in memory, so a write often has no base. A
  # refused write shows the stored card again.

  Scenario: a refused edit of a card that nobody opened does not delete it
    When I keep the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And time passes
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "cat.es gato 0"
    And status should have 1 rejected

  Scenario: a refused edit shows the stored card again
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I set seen of "cat.es" to "3"
    And time passes
    Then the "Spanish" deck should show "cat.es gato 0"
    And status should have the rejection "updateFailed"

  Scenario: an edit that is sent again before the stored card is read is not lost
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "no seat"
    And I set seen of "cat.es" to "1"
    And the reads of local storage are held
    And time passes
    And the remote stops rejecting "cat.es"
    And the remote push is unavailable
    And I retry the rejection
    And the reads of local storage answer
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then the "Spanish" deck should show "cat.es el gato 1"
    And status should have 1 pending

  Scenario: a new edit stays when the one before it is refused
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I set seen of "cat.es" to "3"
    And the reads of local storage are held
    And time passes
    And I set seen of "cat.es" to "4"
    And the reads of local storage answer
    Then the "Spanish" deck should show "cat.es gato 4"

  Scenario: a refused remove brings back the card as it is now
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I remove "cat.es"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 4    |
    And time passes
    Then the "Spanish" deck should show "cat.es el gato 4"

  # A conflict gives the card of the remote, and the edit moves onto it.

  Scenario: an edit that goes again after a conflict does not go to storage
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I set seen of "cat.es" to "3"
    And time passes
    Then the "Spanish" deck should show "cat.es el gato 3"
    And local should have "cat.es gato 0"

  Scenario: an old conflict does not go over a newer card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 2    |
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | un gato     | 0    |
    And time passes
    Then status should have the rejection "updateConflict"
    And the "Spanish" deck should show "cat.es un gato 0"
    And local should have "cat.es un gato 0"

  # A saved write is in its deck at once. The follow brings it later.

  Scenario: a new card does not disappear between its answer and its follow
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" is held
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    Then status should have 0 pending
    When I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "rain.es lluvia 0"

  Scenario: a saved remove leaves its deck at once
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" is held
    And I remove "cat.es"
    And time passes
    Then status should have 0 pending
    And local should not have "cat.es"
    When I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the "Spanish" deck should not show "cat.es"
    And the "Spanish" deck should claim "local"

  Scenario: a remove saved while the cards are read is not lost
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I close the "Spanish" deck
    And the follow of "Spanish" is held
    And I remove "cat.es"
    And the reads of local storage are held
    And I open the "Spanish" deck filtered by seen "0"
    And time passes
    And the reads of local storage answer
    Then the "Spanish" deck should show "dog.es perro 0"
    And the "Spanish" deck should not show "cat.es"

  # Another person made the card again before our answer arrives.

  Scenario: the answer to a remove does not take away a newer card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I remove "cat.es"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    Then the "Spanish" deck should not show "cat.es"
    When time passes
    Then status should have 0 pending
    And local should have "cat.es el gato 0"
    And the "Spanish" deck should show "cat.es el gato 0"

  # The follow sent the card before my remove reached the remote.

  Scenario: a saved remove does not come back in a live list
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the follow of "Spanish" is held
    And I remove "cat.es"
    And an older change of the follow of "Spanish" arrives
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And time passes
    And the follow of "Spanish" is no longer held
    Then all cards should not show "cat.es"

  # A card is saved, then deleted by another person, before our answer arrives.

  Scenario: the answer to a write does not bring back a card that left
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" removes "cat.es"
    And time passes
    Then status should have 0 pending
    And status should have 0 rejected
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a new card that left before its answer is not in its deck
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I open all cards seen "0"
    And time passes
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And the follow of "Spanish" removes "rain.es"
    And time passes
    And I go "offline"
    And I restart the app
    And I open the "Spanish" deck
    Then the "Spanish" deck should not show "rain.es"

  Scenario: an answer that comes while a removal is stored does not bring the card back
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I set seen of "cat.es" to "3"
    And the reads of local storage are held
    And the follow of "Spanish" removes "cat.es"
    And time passes
    And the reads of local storage answer
    Then status should have 0 pending
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  # "Left this deck" says nothing about a write whose answer is on its way. Two
  # connections have no order between them.

  Scenario: moving a card between two kept decks is no conflict
    When I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And I open the "Spanish" deck
    And I open the "French" deck
    And I move "cat.es" to the "French" deck
    And the follow of "Spanish" removes "cat.es"
    Then the "French" deck should show "cat.es gato 0"
    When time passes
    Then status should have 0 rejected
    And status should have 0 pending
    And the "Spanish" deck should not show "cat.es"
    And the "French" deck should show "cat.es gato 0"

  Scenario: an edit of a card that left is a conflict
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I set seen of "cat.es" to "3"
    And the remote removes "cat.es"
    And time passes
    Then status should have the rejection "updateConflict"
    And status should have 0 pending
    And local should not have "cat.es"

  Scenario: an edit of a card that stays in another kept deck is no conflict
    When the card "cat.es" is also in the "French" deck
    And I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" removes "cat.es"
    Then status should have 1 pending
    And status should have 0 rejected

  # The edit is refused, and the card is still in the other list.

  Scenario: a live list shows a card that left without its refused edit
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" removes "cat.es"
    Then status should have the rejection "updateConflict"
    And all cards should show "cat.es gato 0"

  Scenario: a live list shows the card of a conflict after it left
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | klingon | cat     | un gato     | 0    |
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" removes "cat.es"
    And time passes
    Then status should have the rejection "updateConflict"
    And all cards should show "cat.es un gato 0"

  # Alice moves a card into the deck and out again, before my edit is answered.
  # Another list still has it.

  Scenario: a card that came and left before the answer to an edit is not in the deck
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I open all cards seen "0"
    And time passes
    And I upsert
      | id     | deck   | english | translation | seen |
      | cat.fr | french | cat     | minou       | 0    |
    And an older change of the follow of "Spanish" arrives
      | id     | deck    | english | translation | seen |
      | cat.fr | spanish | cat     | chat        | 0    |
    And the follow of "Spanish" removes "cat.fr"
    And time passes
    Then status should have 0 pending
    And the "Spanish" deck should not show "cat.fr"

  # Offline, I move a card to another deck. Alice deletes it.

  Scenario: a deleted card leaves its deck when a move of it waits
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I open all cards seen "0"
    And time passes
    And the remote push is unavailable
    And I move "cat.es" to the "French" deck
    And the follow of "Spanish" removes "cat.es"
    Then status should have the rejection "updateConflict"
    And the "Spanish" deck should not show "cat.es"

  Scenario: a card whose move is refused after it left is in no deck
    When I keep the "Spanish" and "French" decks together
    And time passes
    And I open the "Spanish" deck
    And I open the "French" deck
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | klingon | cat     | vIghro'     | 0    |
    And I move "cat.es" to the "French" deck
    And the follow of "Spanish" removes "cat.es"
    And time passes
    Then status should have the rejection "updateConflict"
    And the "French" deck should not show "cat.es"

  Scenario: a refused move leaves the deck that it joined
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I open all cards seen "0"
    And time passes
    And the remote push is unavailable
    And I move "cat.fr" to the "Spanish" deck
    And the remote is updated with
      | id     | deck    | english | translation | seen |
      | cat.fr | klingon | cat     | vIghro'     | 0    |
    And 35 seconds pass
    And time passes
    Then status should have the rejection "updateConflict"
    And the "Spanish" deck should not show "cat.fr"

  # The refusal puts the card back. It was deleted meanwhile, and the source said
  # so before.

  Scenario: a live list is asked again after a refused edit
    When the remote supports live queries
    And I open all cards seen "0"
    And time passes
    And the remote rejects "cat.es" with "no seat"
    And I move "cat.es" to the "French" deck
    And the remote removes "cat.es"
    And time passes
    Then all cards should show "cat.es gato 0"
    When 1 minutes pass
    And time passes
    Then all cards should not show "cat.es"

  Scenario: a live list shows a card that left without an edit refused later
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the remote rejects "cat.es" with "forbidden"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And the follow of "Spanish" removes "cat.es"
    And time passes
    Then status should have the rejection "updateFailed"
    And all cards should show "cat.es gato 0"

  # The card only left the deck. The person removes it everywhere.

  Scenario: a remove that waits still goes after its card left the deck
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I remove "cat.es"
    And the follow of "Spanish" removes "cat.es"
    Then status should have 1 pending
    When the remote rejects "cat.es" with "forbidden"
    And the remote push recovers
    And 15 seconds pass
    And time passes
    Then status should have the rejection "removeFailed"
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  # ==== Storage

  Scenario: the purge leaves a kept deck that nobody opened
    When I keep the "Spanish" deck
    And time passes
    And 50 days pass
    Then local should have "cat.es gato 0"

  # A purge that does not know the kept decks deletes them, and their stamp still
  # says that they are complete.

  Scenario: the first purge after a start leaves a kept deck
    When I keep the "Spanish" deck
    And time passes
    And I go "offline"
    And the reads of local storage are held
    And I restart the app
    And 30 seconds pass
    And the reads of local storage answer
    And I open the "Spanish" deck
    Then the "Spanish" deck should show "cat.es gato 0"
    And the "Spanish" deck should claim "local"

  # The answer to a write must find its card in a kept deck, so nothing is sent
  # before the kept decks are known.

  Scenario: a write that waits is sent after the kept decks are known
    When I keep the "Spanish" deck
    And time passes
    And I go "offline"
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    And I go "online"
    Then the remote push should have been attempted 1 time
    When the reads of local storage are held
    And I restart the app
    And the next 3 reads of local storage answer
    Then status should have 1 pending
    And the remote push should have been attempted 1 time
    When the reads of local storage answer
    Then the remote push should have been attempted 2 times

  Scenario: a choice to keep a deck survives a restart
    When I keep the "Spanish" deck
    And time passes
    And I restart the app
    Then I should keep "Spanish" as "local"
    When 15 seconds pass
    And time passes
    Then I should keep "Spanish" as "fresh"
    And the follow of "Spanish" should have opened with the stored stamp

  # A follow opens at a heartbeat: at the start, an older store can still write
  # what it has.

  Scenario: a kept deck is not followed before the first heartbeat
    When I keep the "Spanish" deck
    And time passes
    And I restart the app
    Then the follow of "Spanish" should have opened 1 time
    When 15 seconds pass
    Then the follow of "Spanish" should have opened 2 times

  # An entry whose card is missing means that storage lost a card. The deck claims
  # nothing, and is downloaded again.

  Scenario: a kept deck that lost a card is not complete
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" stops
    And I go "offline"
    And local storage loses the card "cat.es"
    And I open the "Spanish" deck
    Then the "Spanish" deck should claim "partial"
    And I should keep "Spanish" as "partial"
    When I go "online"
    And 30 seconds pass
    And time passes
    Then the "Spanish" deck should show "cat.es gato 0"
    And the "Spanish" deck should claim "fresh"
    And the follow of "Spanish" should have opened with no stamp

  Scenario: a followed deck that lost a card is downloaded again
    When I keep the "Spanish" deck
    And time passes
    And local storage loses the card "cat.es"
    And I open the "Spanish" deck
    Then the follow teardown of "Spanish" should have run 1 time
    When 15 seconds pass
    And time passes
    Then the "Spanish" deck should show "cat.es gato 0"
    And I should keep "Spanish" as "fresh"

  Scenario: a query in a followed deck that lost a card asks the remote at once
    When I keep the "Spanish" deck
    And time passes
    And local storage loses the card "cat.es"
    And I open the "Spanish" deck
    And time passes
    Then the "Spanish" deck should show "cat.es gato 0"

  Scenario: a deck that lost a card is not complete after a restart
    When I keep the "Spanish" deck
    And time passes
    And I go "offline"
    And local storage loses the card "cat.es"
    And I open the "Spanish" deck
    And I restart the app
    Then I should keep "Spanish" as "partial"

  # A card of a kept deck has no synthetic record.

  Scenario: the purge forgets the record of a sent card when its deck has it
    When I keep the "Spanish" deck
    And time passes
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And time passes
    And 4 days pass
    Then no query record should root "rain.es"
    And local should have "rain.es lluvia 0"

  Scenario: an edit of a card that its deck has makes no record
    When I keep the "Spanish" deck
    And time passes
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 3    |
    Then no query record should root "cat.es"

  # ==== A false scope

  # When a query passes from its last answer to its deck, a card of that answer
  # that is not in the deck shows that the app named the wrong deck.

  Scenario: a query that names the wrong deck is told
    When the app says that all cards are in the "Spanish" deck
    And I open all cards seen "0"
    And time passes
    And I keep the "Spanish" deck
    And time passes
    Then I should have been told that "cat.fr" is not in "Spanish"

  Scenario: a new card that waits is not a false scope
    When I open the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I keep the "Spanish" deck
    And time passes
    Then I should have been told nothing
    And the "Spanish" deck should show "rain.es lluvia 0"

  # These cards left the deck, or the deck is not downloaded.

  Scenario: a card that left its deck is not a false scope
    When the remote supports live queries
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" removes "cat.es"
    And the follow of "Spanish" stops
    And the follow of "Spanish" does not say that it is live
    And 1 minutes pass
    And the follow of "Spanish" says that it is live
    Then I should keep "Spanish" as "fresh"
    And I should have been told nothing

  Scenario: a card of a request that left its deck is not a false scope
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" stops
    And I open all cards seen "0"
    And I open the "Spanish" deck
    And time passes
    And the card "cat.es" leaves the "Spanish" deck
    And 15 seconds pass
    And time passes
    Then I should keep "Spanish" as "fresh"
    And I should have been told nothing

  Scenario: a deck that is not downloaded has no false scope
    When I open the "Spanish" deck
    And time passes
    And the follow of "Spanish" is held
    And I keep the "Spanish" deck
    And the follow of "Spanish" says that it is live
    Then I should have been told nothing

  # ==== Release

  # After a release, the cards have no record, because the queries of a kept deck
  # have none. They go at the next purge, not after 30 days.

  Scenario: a released deck stays until the next purge
    When I keep the "Spanish" deck
    And time passes
    And 15 seconds pass
    And I release the "Spanish" deck
    Then local should have "cat.es gato 0"
    And I should not keep "Spanish"
    And the follow teardown of "Spanish" should have run 1 time
    When 4 days pass
    Then local should not have "cat.es"

  Scenario: a deck that is released and kept again is downloaded again
    When I keep the "Spanish" deck
    And time passes
    And I release the "Spanish" deck
    And I keep the "Spanish" deck
    Then I should keep "Spanish" as "partial"
    And the follow of "Spanish" should have opened with no stamp

  Scenario: a released deck is not kept after a restart
    When I keep the "Spanish" deck
    And time passes
    And I release the "Spanish" deck
    And I restart the app
    Then I should not keep "Spanish"

  Scenario: a released deck on the screen asks the remote again
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I release the "Spanish" deck
    And 1 minutes pass
    Then the remote should have been asked for "Spanish" 1 time

  Scenario: a deck that is released before its cards are read is answered
    When I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And I go "offline"
    And the reads of local storage are held
    And I open the "French" deck
    And I release the "Spanish" deck
    And I open the "Spanish" deck
    And the reads of local storage answer
    Then the "Spanish" deck should show "cat.es gato 0"
    And the "Spanish" deck should claim "partial"

  Scenario: an edit refused after its deck was released leaves the card
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "no seat"
    And I set seen of "cat.es" to "1"
    And the follow of "Spanish" delivers
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I release the "Spanish" deck
    And time passes
    Then the "Spanish" deck should show "cat.es el gato 0"
    And local should have "cat.es el gato 0"

  # ==== Drop

  Scenario: a dropped deck leaves the device at once
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I drop the "Spanish" deck
    Then local should not have "cat.es"
    And the "Spanish" deck should not show "cat.es"
    And I should not keep "Spanish"
    And local storage should be empty

  Scenario: a dropped deck leaves a card that another kept deck has
    When the card "cat.es" is also in the "French" deck
    And I keep the "Spanish" deck
    And I keep the "French" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And I drop the "Spanish" deck
    Then local should have "cat.es gato 0"
    And local should not have "dog.es"
    And all cards should show "cat.es gato 0"
    And all cards should not show "dog.es"

  # A drop deletes the stored answers of the queries in the deck, and takes its
  # cards out of every other one.

  Scenario: an old answer does not say that a dropped deck is empty
    When I open the "Spanish" deck
    And time passes
    And I close the "Spanish" deck
    And 6 minutes pass
    And I keep the "Spanish" deck
    And time passes
    And I drop the "Spanish" deck
    And I go "offline"
    And I open the "Spanish" deck
    Then the "Spanish" deck should be offline with no data

  Scenario: the stored answer of another list does not name a dropped card
    When I open all cards seen "0"
    And time passes
    And I restart the app
    And I keep the "Spanish" deck
    And time passes
    And I drop the "Spanish" deck
    Then no query record should list "cat.es"
    When I go "offline"
    And I open all cards seen "0"
    Then all cards should show "cat.fr chat 0"
    And all cards should claim "local"

  Scenario: a drop deletes a deck that was only seen
    When I open the "Spanish" deck
    And time passes
    And I drop the "Spanish" deck
    Then local should not have "cat.es"
    And the "Spanish" deck should not show "cat.es"

  Scenario: a refused write of a dropped deck does not bring the card back
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I go "offline"
    And I set seen of "cat.es" to "3"
    And I drop the "Spanish" deck
    And I restart the app
    And I go "online"
    And 30 seconds pass
    And time passes
    And I open all cards seen "3"
    Then status should have 1 rejected
    And status should have the rejection "updateFailed"
    And all cards should not show "cat.es"
    And local should not have "cat.es"

  # The remote saved the write just before the person lost the deck.

  # Alice moved the card into the deck while it waited to be removed.

  Scenario: a refused remove of a card that moved to a dropped deck does not bring it back
    When I open the "Spanish" deck
    And I open the "French" deck
    And time passes
    And the remote conflicts "cat.fr" with
      | id     | deck    | english | translation | seen |
      | cat.fr | spanish | cat     | gato        | 0    |
    And I remove "cat.fr"
    And time passes
    And I drop the "Spanish" deck
    And the remote rejects "cat.fr" with "forbidden"
    And 15 seconds pass
    And time passes
    Then status should have the rejection "removeFailed"
    And the "Spanish" deck should not show "cat.fr"
    And local should not have "cat.fr"

  Scenario: a saved write of a dropped deck does not bring the card back
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I set seen of "cat.es" to "3"
    And I drop the "Spanish" deck
    And time passes
    Then status should have 0 pending
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a conflict in a dropped deck does not bring the card back
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote conflicts "cat.es" with
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I set seen of "cat.es" to "3"
    And I drop the "Spanish" deck
    And time passes
    Then status should have the rejection "updateConflict"
    And status should have 0 pending
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a write that waits in a dropped deck does not show
    When I keep the "Spanish" deck
    And time passes
    And the remote push is unavailable
    And I open the "Spanish" deck
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I drop the "Spanish" deck
    And I go "offline"
    And I open all cards seen "0"
    Then all cards should not show "cat.es"
    And status should have 1 pending

  Scenario: a new card that waits leaves the screen with its dropped deck
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote push is unavailable
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I drop the "Spanish" deck
    Then the "Spanish" deck should not show "rain.es"
    And local should not have "rain.es"
    And status should have 1 pending

  Scenario: an answer asked before a drop does not bring the deck back
    When I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And I drop the "Spanish" deck
    And time passes
    Then all cards should show "cat.fr chat 0"
    And all cards should not show "cat.es"
    And local should not have "cat.es"

  # A request of a kept deck brings a card that the follow has not sent.

  Scenario: a drop leaves no card that only a request brought
    When I keep the "Spanish" deck
    And time passes
    And the follow of "Spanish" stops
    And the remote is updated with
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    And I open the "Spanish" deck
    And time passes
    Then the "Spanish" deck should show "rain.es lluvia 0"
    When I drop the "Spanish" deck
    Then local should not have "rain.es"

  Scenario: an answer asked before a drop brings no card of the deck
    When I open the "Spanish" deck
    And I drop the "Spanish" deck
    And time passes
    Then the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a stored answer that is read during a drop does not bring the deck back
    When I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And I go "offline"
    And I restart the app
    And the reads of local storage are held
    And I open all cards seen "0"
    And I drop the "Spanish" deck
    And the reads of local storage answer
    Then all cards should not show "cat.es"

  Scenario: a refused write of a deck that was only seen does not bring it back
    When I open the "Spanish" deck
    And time passes
    And the remote rejects "cat.es" with "no seat"
    And the remote rejects "dog.es" with "no seat"
    And I remove "cat.es"
    And I move "dog.es" to the "French" deck
    And I drop the "Spanish" deck
    And time passes
    Then status should have 2 rejected
    And the "Spanish" deck should show no card
    And local should not have "cat.es"
    And local should not have "dog.es"

  # An answer of the deck waits for its turn behind the drop.

  Scenario: a dropped deck is not kept again by an answer that waits
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the reads of local storage are held
    And I drop the "Spanish" deck
    And the subscription removes "cat.es"
    And the reads of local storage answer
    And I restart the app
    Then I should not keep "Spanish"

  # A card of the dropped deck can also be in a live list that still has the right
  # to it. The drop takes it away, and the list is asked again.

  Scenario: a live list is asked again after a drop
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And I drop the "Spanish" deck
    Then all cards should not show "cat.es"
    When 1 minutes pass
    And time passes
    Then all cards should show "cat.es gato 0"

  # The remote gave the card again, so the edit stands over it, and a refusal shows
  # the card that the remote has.

  Scenario: a write that waits stands over a card that came back after a drop
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the remote push is unavailable
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | el gato     | 0    |
    And I drop the "Spanish" deck
    And 1 minutes pass
    And time passes
    Then all cards should show "cat.es el gato 0"
    When the remote rejects "cat.es" with "forbidden"
    And the remote push recovers
    And 15 seconds pass
    And time passes
    Then status should have 1 rejected
    And all cards should show "cat.es gato 0"

  Scenario: a remove that waits hides a card that came back after a drop
    When the remote supports live queries
    And I keep the "Spanish" deck
    And time passes
    And I open all cards seen "0"
    And time passes
    And the remote push is unavailable
    And I remove "cat.es"
    And I drop the "Spanish" deck
    And 1 minutes pass
    And time passes
    Then all cards should show "dog.es perro 0"
    And all cards should not show "cat.es"

  # The editor of the card is still open, and saves again.

  Scenario: a write made again after a drop does not bring the old card back
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And I go "offline"
    And I set seen of "cat.es" to "3"
    And I drop the "Spanish" deck
    And I upsert
      | id     | deck    | english | translation | seen |
      | cat.es | spanish | cat     | gato        | 4    |
    And I close the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I restart the app
    And I go "online"
    And time passes
    Then status should have 1 rejected
    And local should not have "cat.es"

  # ==== Lost

  # `lost` is a drop that the remote asks for.

  Scenario: a deck that the person may no longer read leaves the device
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the follow of "Spanish" says that the deck is lost
    Then I should not keep "Spanish"
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"
    And the follow teardown of "Spanish" should have run 1 time

  Scenario: a deck lost while the app was closed leaves at the first follow
    When I keep the "Spanish" deck
    And time passes
    And the remote no longer shows the "Spanish" deck
    And I restart the app
    And 1 minutes pass
    And time passes
    Then I should not keep "Spanish"
    And local should not have "cat.es"

  Scenario: a deck that does not exist is lost
    When I keep the "Atlantis" deck
    And the follow of "Atlantis" says that the deck is lost
    Then I should not keep "Atlantis"

  Scenario: a write that waits goes to the remote after its deck is lost
    When I keep the "Spanish" deck
    And time passes
    And I open the "Spanish" deck
    And the remote rejects "cat.es" with "forbidden"
    And I set seen of "cat.es" to "3"
    And the follow of "Spanish" says that the deck is lost
    And time passes
    Then status should have 1 rejected
    And the "Spanish" deck should not show "cat.es"
    And local should not have "cat.es"

  Scenario: a follow that is closed cannot lose a deck
    When I keep the "Spanish" deck
    And time passes
    And I release the "Spanish" deck
    And I keep the "Spanish" deck
    And the closed follow of "Spanish" says that the deck is lost
    And time passes
    Then I should keep "Spanish" as "fresh"
    And local should have "cat.es gato 0"

  # ==== Clear

  Scenario: clear deletes the kept decks
    When I keep the "Spanish" deck
    And time passes
    And I clear the store
    Then local storage should be empty
    And I should not keep "Spanish"
    And the follow teardown of "Spanish" should have run 1 time
    And the app should know 2 eras

  # The job that runs waits for a read that a clear takes away.

  Scenario: a deck can be kept after a clear that interrupts a read
    When I keep the "Spanish" deck
    And time passes
    And the reads of local storage are held
    And I open the "Spanish" deck
    And I clear the store
    And the reads of local storage answer
    And I keep the "French" deck
    And time passes
    Then I should keep "French" as "fresh"

  Scenario: a write goes to the remote after a clear at the start
    When the reads of local storage are held
    And I restart the app
    And I clear the store
    And the reads of local storage answer
    And I upsert
      | id      | deck    | english | translation | seen |
      | rain.es | spanish | rain    | lluvia      | 0    |
    Then the remote should have "rain.es lluvia 0"

  # ==== With no network

  Scenario: a deck kept with no network is followed at the next connection
    When I go "offline"
    And I keep the "Spanish" deck
    And 1 minutes pass
    Then the follow of "Spanish" should have opened 0 times
    And I should keep "Spanish" as "partial"
    When I go "online"
    And 15 seconds pass
    And time passes
    Then the follow of "Spanish" should have opened 1 time
    And I should keep "Spanish" as "fresh"

  Scenario: a deck kept with no network is still kept after a restart
    When I go "offline"
    And I keep the "Spanish" deck
    And I restart the app
    Then I should keep "Spanish" as "partial"

  Scenario: the app closes its follows when it stops
    When I keep the "Spanish" deck
    And time passes
    And I dispose the app
    Then the follow teardown of "Spanish" should have run 1 time

  # ==== The list of kept decks

  Scenario: a list of the kept decks hears each change
    When I watch the list of kept decks
    And I keep the "Spanish" deck
    And I release the "Spanish" deck
    Then the lists I saw should be
      | decks   |
      |         |
      | spanish |
      |         |

  # With many kept decks, a new list for each would cost more than the follows.

  Scenario: decks that change together make one new list
    When I watch the list of kept decks
    And I keep the "Spanish" and "French" decks together
    Then the lists I saw should be
      | decks          |
      |                |
      | spanish french |
