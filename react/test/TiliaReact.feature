Feature: Tilia React Reactivity

  Scenario: Re-render useTilia component on changes
    Given I render the "Clouds" component
    When I click the change button
    Then I should see cloud "Blue"

  Scenario: Re-render leaf component on changes
    Given I render the "CloudLeaf" component
    When I click the change button
    Then I should see cloud "Blue"

  Scenario: Keep a letter typed just after a leaf mounts in strict mode
    Given I render the finder in strict mode
    When I open the finder and type "abc" at once
    Then the input should have shown "a, ab, abc"

  Scenario: Keep notifying after a leaf render throws
    Given I render a "leaf" that throws
    When I change the flowers to "red"
    Then an observer should see the flowers "red"

  Scenario: Keep notifying after a useTilia render throws
    Given I render a "useTilia component" that throws
    When I change the flowers to "red"
    Then an observer should see the flowers "red"
