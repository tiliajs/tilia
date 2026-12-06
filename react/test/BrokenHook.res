open Clouds
open TiliaReact

@react.component
let make = (~tree: state) => {
  useTilia()
  let flowers = tree.flowers
  if flowers !== "" {
    failwith("render")
  }
  <div> {React.string(flowers)} </div>
}
