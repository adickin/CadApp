# planegcs-shim

`Vendor/planegcs` (the Salusoft89/planegcs extraction of FreeCAD's planegcs
solver) is built for Emscripten/WASM upstream and its `planegcs/` core
sources (`GCS.cpp`, `Geo.cpp`, `Constraints.cpp`, `SubSystem.cpp`,
`qp_eq.cpp` -- CMakeLists.txt's `LibsModule`, the only files this repo
actually compiles) pull in a few headers that don't exist, or don't work
natively, outside that toolchain. Rather than patch the vendored source
(harder to keep in sync with upstream), `Vendor/build-planegcs.sh` puts this
directory ahead of `Vendor/planegcs/planegcs/headers` on the include path so
these shims are found first.

Confirmed by grepping the actual `LibsModule` sources (not the WASM
`bindings.cpp`, which we don't compile) before writing these:

- **`Console.h`**: upstream's copy uses `EM_JS`/`emscripten.h` to forward to
  the JS console. Only `Console::Log(const char*)` (single pre-formatted
  string, always via `.c_str()`) is ever called. This shim forwards to
  `fprintf(stderr, ...)` instead.
- **`boost/graph/adjacency_list.hpp`, `boost_graph_adjacency_list.hpp`,
  `boost/graph/connected_components.hpp`**: `GCS.cpp`'s `dfs` step uses
  exactly `boost::adjacency_list<vecS, vecS, undirectedS>` +
  `add_vertex`/`add_edge`/`num_vertices`/`connected_components` to partition
  the param/constraint graph into decoupled components -- a plain undirected
  connected-components problem. Real Boost.Graph is header-only but has a
  wide transitive dependency footprint (property_map, mpl, type_traits,
  iterator, concept_check, ...) not worth vendoring for one algorithm; these
  shims implement just the four functions actually called, using a
  union-find internally.
- **`boost/graph/graph_concepts.hpp`**: included by `Constraints.cpp` but
  nothing in the compiled sources actually references anything from it
  (no `BOOST_CONCEPT_ASSERT` or similar) -- empty stub.
- **`boost/math/constants/constants.hpp`**: included by `Geo.h` but,
  likewise, nothing in the compiled sources calls into it (the codebase uses
  C++20 `std::numbers::pi` elsewhere) -- empty stub.
- **`FCConfig.h`/`FCGlobal.h`**: upstream's own copies (in
  `Vendor/planegcs/planegcs/headers/`) are plain preprocessor macro files
  with a working `FC_OS_MACOSX` branch and no Emscripten dependency -- used
  as-is, not shimmed here.

If `Vendor/planegcs` is ever updated, re-run the greps in
`Vendor/build-planegcs.sh`'s comments against the new `LibsModule` sources to
confirm this shim's coverage is still complete before building.
