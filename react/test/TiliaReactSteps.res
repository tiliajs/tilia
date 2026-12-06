open EpureVitest
open Test
// Import components
open Clouds
open Tilia

given1("I render the {string} component", ({step}, compName) => {
  let host = createElement("div")
  appendChild(host)

  let tree: state = tilia({
    flowers: "Are nice",
    clouds: {
      morning: "can be pink",
      evening: "can be dark",
    },
  })

  let onClick = () => {
    tree.clouds.evening = "Blue"
  }

  let jsx = switch compName {
  | "Clouds" => <Clouds tree onClick />
  | "CloudLeaf" => <CloudLeaf tree onClick />
  | _ => failwith("Unknown component: " ++ compName)
  }

  let _ = renderWithOptions(jsx, {container: host})
  let screen = within(host)

  step("I click the change button", async () => {
    let user = userEvent->setup
    let btn = screen->getByRole("button")
    await user->click(btn)
  })

  step("I should see cloud {string}", async expected => {
    await waitFor(async () => {
      Test.expect(screen->getByRole("cloud")->textContent)->toContain(expected)
    })
  })
})

given("I render the finder in strict mode", ({step}) => {
  let host = createElement("div")
  appendChild(host)
  setActEnvironment(false)
  let app = Finder.make()
  let root = createRoot(host)
  root->renderRoot(
    <React.StrictMode>
      <Finder.Page app />
    </React.StrictMode>,
  )
  let shown = []

  step("I open the finder and type {string} at once", async text => {
    // The page and its effects are in place.
    await wait(20)
    press(host->querySelector("button"))
    // Microtasks only: a timer would let React run the deferred effects.
    let count = ref(0)
    while Nullable.isNullable(host->find("input")) && count.contents < 100 {
      count := count.contents + 1
      await microtask()
    }
    let input = host->querySelector("input")
    for i in 0 to String.length(text) - 1 {
      typeIn(input, value(input) ++ String.charAt(text, i))
      shown->Array.push(value(input))
      await tick()
    }
  })

  step("the input should have shown {string}", async expected => {
    root->unmount
    setActEnvironment(true)
    Test.expect(shown->Array.join(", "))->toBe(expected)
  })
})

given1("I render a {string} that throws", ({step}, name) => {
  let host = createElement("div")
  appendChild(host)
  setActEnvironment(false)
  let tree: state = tilia({
    flowers: "Are nice",
    clouds: {morning: "can be pink", evening: "can be dark"},
  })
  let seen = []
  let stop = observe(() => seen->Array.push(tree.flowers))
  let root = createRootWithOptions(host, {onUncaughtError: (_, _) => ()})
  root->renderRoot(
    switch name {
    | "leaf" => <BrokenLeaf tree />
    | "useTilia component" => <BrokenHook tree />
    | _ => failwith("Unknown component: " ++ name)
    },
  )

  step("I change the flowers to {string}", async flowers => {
    await wait(20)
    tree.flowers = flowers
  })

  step("an observer should see the flowers {string}", async expected => {
    stop()
    root->unmount
    setActEnvironment(true)
    Test.expect(seen->Array.join(", "))->toBe("Are nice, " ++ expected)
  })
})
