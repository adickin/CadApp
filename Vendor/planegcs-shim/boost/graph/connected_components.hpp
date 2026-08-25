// Minimal native stand-in for Boost.Graph's connected_components algorithm,
// implemented via union-find. See ../../README.md and adjacency_list.hpp.
#ifndef PLANEGCS_SHIM_BOOST_CONNECTED_COMPONENTS_HPP
#define PLANEGCS_SHIM_BOOST_CONNECTED_COMPONENTS_HPP

#include "adjacency_list.hpp"
#include <numeric>
#include <vector>

namespace boost {
namespace shim_detail {

class DisjointSet {
public:
    explicit DisjointSet(std::size_t n) : parent(n) {
        std::iota(parent.begin(), parent.end(), 0);
    }

    std::size_t find(std::size_t x) {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    }

    void unite(std::size_t a, std::size_t b) {
        a = find(a);
        b = find(b);
        if (a != b) {
            parent[a] = b;
        }
    }

private:
    std::vector<std::size_t> parent;
};

} // namespace shim_detail

// `components` receives a 0-based, contiguous component id per vertex
// (matching Boost.Graph's contract) via operator[]; GCS.cpp passes a raw
// int* (&components[0] of a std::vector<int>).
template <typename OutEdgeListS, typename VertexListS, typename DirectedS, typename ComponentMap>
int connected_components(const adjacency_list<OutEdgeListS, VertexListS, DirectedS>& g, ComponentMap components) {
    const std::size_t n = num_vertices(g);
    shim_detail::DisjointSet dsu(n);
    for (const auto& edge : g.edges) {
        dsu.unite(edge.first, edge.second);
    }

    std::vector<int> rootToComponent(n, -1);
    int nextComponentId = 0;
    for (std::size_t i = 0; i < n; ++i) {
        const std::size_t root = dsu.find(i);
        if (rootToComponent[root] == -1) {
            rootToComponent[root] = nextComponentId++;
        }
        components[i] = rootToComponent[root];
    }
    return nextComponentId;
}

} // namespace boost

#endif // PLANEGCS_SHIM_BOOST_CONNECTED_COMPONENTS_HPP
