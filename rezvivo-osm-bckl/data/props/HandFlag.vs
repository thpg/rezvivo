// The pole and the fabric share a mesh. Only the sheet starts at the seam.
uniform vec4 flagGrid; // seam X, top Y, columns/metre, rows/metre
const int flagCols = 7;
const int flagRows = 4;
uniform vec3 flagCloth[28];

void clothRow(int row, int i, float t, out vec3 point, out vec3 tangent)
{
    int start = row * flagCols;
    vec3 b = flagCloth[start + i];
    vec3 c = flagCloth[start + i + 1];
    vec3 a = flagCloth[start + (i == 0 ? 0 : i - 1)];
    vec3 d = flagCloth[start + (i + 2 >= flagCols ? flagCols - 1 : i + 2)];
    vec3 m = 0.5 * (c - a);
    vec3 n = 0.5 * (d - b);
    vec3 q = 3.0 * (c - b) - 2.0 * m - n;
    vec3 r = 2.0 * (b - c) + m + n;
    point = b + t * (m + t * (q + t * r));
    tangent = m + t * (2.0 * q + t * 3.0 * r);
}

void PLUG_vertex_object_space(inout vec4 vertex, inout vec3 normal)
{
    if (vertex.x < flagGrid.x - 0.0001) return;
    float x = clamp((vertex.x - flagGrid.x) * flagGrid.z, 0.0, float(flagCols - 1));
    float y = clamp((flagGrid.y - vertex.y) * flagGrid.w, 0.0, float(flagRows - 1));
    int col = int(min(floor(x), float(flagCols - 2)));
    int row = int(min(floor(y), float(flagRows - 2)));
    vec3 a, b, ta, tb;
    clothRow(row,     col, x - float(col), a, ta);
    clothRow(row + 1, col, x - float(col), b, tb);
    float v = y - float(row);
    vertex.xyz = mix(a, b, v);
    vec3 n = cross(mix(ta, tb, v), a - b);
    if (dot(n, n) > 1.0e-12) normal = normalize(n);
}
