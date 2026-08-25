// Near-empty stub: included by Constraints.cpp but nothing in the sources
// this repo compiles (LibsModule in Vendor/planegcs/planegcs/CMakeLists.txt)
// references anything from Boost's actual graph_concepts.hpp. See
// ../../README.md. The <cassert> include matters, though: Constraints.cpp
// uses bare assert() later in the file without including <cassert> itself
// (its own #include is dead-guarded behind `#if DEBUG_DERIVS`, permanently
// 0) -- against real Boost this was silently satisfied by graph_concepts.hpp
// transitively pulling in <cassert>, so this shim preserves that.
#ifndef PLANEGCS_SHIM_BOOST_GRAPH_CONCEPTS_HPP
#define PLANEGCS_SHIM_BOOST_GRAPH_CONCEPTS_HPP
#include <cassert>
#endif // PLANEGCS_SHIM_BOOST_GRAPH_CONCEPTS_HPP
