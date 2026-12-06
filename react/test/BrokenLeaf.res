open Clouds
open TiliaReact

@react.component
let make = leaf((~tree: state) => {
  let flowers = tree.flowers
  if flowers !== "" {
    failwith("render")
  }
  <div> {React.string(flowers)} </div>
})
