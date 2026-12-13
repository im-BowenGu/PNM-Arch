// =============================================================================
// fabric_geometry.vh — snake-grid coordinates for GEOMETRIC sparse routing.
//
// Include this file *inside* a module body, after the ROWS/COLS/WINDOW
// parameters and the NTILES localparam are declared.  It defines constant
// functions used to build the per-tile Manhattan window; it does not declare
// any state or config bits.
//
// Coordinate convention (shared with gen_fabric_config.py:snake_coord):
//
//   tile index t -> (row, col) by snake row-major order.
//   row   = t / COLS
//   base  = t % COLS
//   col   = base                if row is even  (left to right)
//           COLS - 1 - base     if row is odd   (right to left)
//
// So row 0 runs left-to-right, row 1 right-to-left, row 2 left-to-right, ...
// Consecutive tile indices are always Manhattan-adjacent, including at the row
// turns.  The geometric window is Manhattan distance on this mapping, not a
// physical placement or switchbox model.
//
// A tile's geometric candidate slots are the strictly earlier tiles (u < t)
// whose Manhattan distance to t is <= WINDOW, in increasing-u order.  The
// u < t restriction is what keeps the routing graph a DAG: the Manhattan
// neighbourhood alone can contain later tiles too.
// =============================================================================

    function integer fabric_geo_row;
        input integer idx;
        begin
            fabric_geo_row = idx / COLS;
        end
    endfunction

    function integer fabric_geo_col;
        input integer idx;
        integer row;
        begin
            row = idx / COLS;
            if ((row % 2) == 1)
                fabric_geo_col = COLS - 1 - (idx % COLS);
            else
                fabric_geo_col = idx % COLS;
        end
    endfunction

    function integer fabric_geo_dist;
        input integer a;
        input integer b;
        integer dr;
        integer dc;
        begin
            dr = fabric_geo_row(a) - fabric_geo_row(b);
            dc = fabric_geo_col(a) - fabric_geo_col(b);
            if (dr < 0) dr = -dr;
            if (dc < 0) dc = -dc;
            fabric_geo_dist = dr + dc;
        end
    endfunction

    // Number of strictly earlier tiles inside the Manhattan window of owner.
    function integer fabric_geo_count;
        input integer owner;
        integer u;
        begin
            fabric_geo_count = 0;
            for (u = 0; u < owner; u = u + 1)
                if (fabric_geo_dist(owner, u) <= WINDOW)
                    fabric_geo_count = fabric_geo_count + 1;
        end
    endfunction

    // Largest candidate count over every tile (at least 1, so a one-tile
    // fabric still has a legal (empty) slot vector).
    function integer fabric_geo_max_count;
        input integer unused;
        integer t;
        integer c;
        integer m;
        begin
            m = 0;
            for (t = 0; t < NTILES; t = t + 1) begin
                c = fabric_geo_count(t);
                if (c > m) m = c;
            end
            if (m < 1) m = 1;
            fabric_geo_max_count = m;
        end
    endfunction

    // Tile index in candidate slot `rank` for `owner`, or -1 for an unused
    // slot.  Candidates are scanned in increasing tile index.
    function integer fabric_geo_tap;
        input integer owner;
        input integer rank;
        integer u;
        integer seen;
        begin
            fabric_geo_tap = -1;
            seen = 0;
            for (u = 0; u < owner; u = u + 1) begin
                if (fabric_geo_dist(owner, u) <= WINDOW) begin
                    if (seen == rank)
                        fabric_geo_tap = u;
                    seen = seen + 1;
                end
            end
        end
    endfunction
