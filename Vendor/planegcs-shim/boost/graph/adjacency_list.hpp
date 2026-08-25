// Minimal native stand-in for Boost.Graph's adjacency_list, covering only
// the API surface GCS.cpp's connected-components partitioning step actually
// calls: add_vertex, add_edge, num_vertices. See ../../README.md.
#ifndef PLANEGCS_SHIM_BOOST_ADJACENCY_LIST_HPP
#define PLANEGCS_SHIM_BOOST_ADJACENCY_LIST_HPP

#include <cstddef>
#include <utility>
#include <vector>

namespace boost {

struct vecS {};
struct undirectedS {};

template <typename OutEdgeListS = vecS, typename VertexListS = vecS, typename DirectedS = undirectedS>
class adjacency_list {
public:
    std::size_t vertexCount = 0;
    std::vector<std::pair<std::size_t, std::size_t>> edges;
};

template <typename OutEdgeListS, typename VertexListS, typename DirectedS>
std::size_t add_vertex(adjacency_list<OutEdgeListS, VertexListS, DirectedS>& g) {
    return g.vertexCount++;
}

template <typename OutEdgeListS, typename VertexListS, typename DirectedS>
void add_edge(std::size_t u, std::size_t v, adjacency_list<OutEdgeListS, VertexListS, DirectedS>& g) {
    g.edges.emplace_back(u, v);
}

template <typename OutEdgeListS, typename VertexListS, typename DirectedS>
std::size_t num_vertices(const adjacency_list<OutEdgeListS, VertexListS, DirectedS>& g) {
    return g.vertexCount;
}

} // namespace boost

#endif // PLANEGCS_SHIM_BOOST_ADJACENCY_LIST_HPP
