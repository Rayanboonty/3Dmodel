package net.practicepvp.build;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.zip.GZIPInputStream;

/**
 * "Club Spawn": the MCPVP.CLUB-style spawn map (by Xter/SFFredd) the server owner uploaded, converted from Bedrock to
 * Java block by block (stairs corners, slabs, doors, trapdoors, signs, walls, leaves, water...). Stored in the jar
 * as lobbies/club_spawn.vrmap: a palette and run-length coded columns. Its ground (y 70 in the original world) sits on
 * the build height the admin picks.
 */
public final class ClubSpawnDesign extends Voxels {
    /** Ground level of the plaza in the original map. */
    private static final int GROUND = 70;
    private static final int[] DIMS = dims();

    public ClubSpawnDesign(int cx, int floorY, int cz, long seed) {
        super(cx, floorY, cz, Math.max(DIMS[0], DIMS[2]) / 2, DIMS[4] - GROUND, DIMS[4] + DIMS[1] - 1 - GROUND, seed);
        this.load();
        int sx = 197 - (DIMS[3] + DIMS[0] / 2);
        int sz = 202 - (DIMS[5] + DIMS[2] / 2);
        // 1.1.0: a new centre - a calm wooden square round a great oak (the two black discs are gone)
        this.square(sx, sz);
        this.finish();
        // the spawn: the porch on the south side, looking north at the oak
        this.spawn = new double[]{sx + 0.5, 2.0, sz + 10.5, 180.0};
        for (int i = 0; i < 8; i++) {
            double a = Math.PI * 2 * i / 8 + Math.PI / 8;
            int nx = sx + (int)Math.round(Math.cos(a) * 15);
            int nz = sz - 2 + (int)Math.round(Math.sin(a) * 13);
            this.npc(nx + 0.5, this.top(nx, nz) + 1, nz + 0.5);
        }
    }

    // ------------------------------------------------------------------ 1.1.0: the square

    private static final int SQ = 22;

    private static double h(long salt, int x, int z) {
        long v = salt * 0x9E3779B97F4A7C15L ^ x * 0xC2B2AE3D27D4EB4FL ^ z * 0x165667B19E3779F9L;
        v = (v ^ v >>> 31) * 0xBF58476D1CE4E5B9L;
        v ^= v >>> 29;
        return (v & 0xFFFFFF) / (double)0x1000000;
    }

    private void fillBox(int x0, int y0, int z0, int x1, int y1, int z1, String b) {
        for (int x = Math.min(x0, x1); x <= Math.max(x0, x1); x++) {
            for (int y = Math.min(y0, y1); y <= Math.max(y0, y1); y++) {
                for (int z = Math.min(z0, z1); z <= Math.max(z0, z1); z++) {
                    this.set(x, y, z, b);
                }
            }
        }
    }

    /** The square: cleared, re-paved and built up, centred on the old spawn (cx, cz). */
    private void square(int cx, int cz) {
        // clear: everything above the plaza in a slightly ragged circle; holes under it filled
        for (int dx = -SQ - 2; dx <= SQ + 2; dx++) {
            for (int dz = -SQ - 2; dz <= SQ + 2; dz++) {
                double r = Math.hypot(dx, dz * 1.05) - (SQ - 1.5 + h(11, dx, dz) * 2.0);
                if (r > 0) {
                    continue;
                }

                int x = cx + dx;
                int z = cz + dz;
                for (int y = 1; y <= 40; y++) {
                    this.set(x, y, z, "air");
                }

                for (int y = -5; y <= -1; y++) {
                    this.set(x, y, z, "dirt");
                }

                // ground: a worn earth square, stone and gravel round the edge, cobble lanes
                double ring = Math.hypot(dx, dz);
                double v = h(13, dx, dz);
                String g;
                if (Math.abs(dx) <= 1 && dz > 4 || Math.abs(dz + 2) <= 1 && Math.abs(dx) > 9) {
                    g = v < 0.3 ? "mossy_cobblestone" : (v < 0.6 ? "cobblestone" : "stone");
                } else if (ring > SQ - 4) {
                    g = v < 0.35 ? "gravel" : (v < 0.6 ? "coarse_dirt" : "grass_block");
                } else {
                    g = v < 0.55 ? "dirt_path" : (v < 0.8 ? "packed_mud" : (v < 0.93 ? "coarse_dirt" : "rooted_dirt"));
                }

                this.set(x, 0, z, g);
            }
        }

        this.greatOak(cx, cz - 8);
        this.porch(cx, cz + 10);
        this.pond(cx - 12, cz - 3);
        this.gazebo(cx + 13, cz - 4);
        this.campfire(cx - 12, cz + 9);
        this.stalls(cx + 12, cz + 9);
        // lantern posts round the square and string lights between some of them
        for (int i = 0; i < 12; i++) {
            double a = Math.PI * 2 * i / 12;
            int x = cx + (int)Math.round(Math.cos(a) * (SQ - 3));
            int z = cz + (int)Math.round(Math.sin(a) * (SQ - 3));
            if (!this.empty(x, 1, z)) {
                continue;
            }

            this.set(x, 1, z, "spruce_fence");
            this.set(x, 2, z, "spruce_fence");
            this.set(x, 3, z, "spruce_fence");
            this.set(x, 4, z, "lantern[hanging=false]");
        }
    }

    /** A great old oak: a thick buttressed trunk, heavy branches, a wide layered crown, lanterns on chains. */
    private void greatOak(int x, int z) {
        // deck round it: a raised spruce ring with benches and planters
        for (int dx = -8; dx <= 8; dx++) {
            for (int dz = -8; dz <= 8; dz++) {
                double r = Math.hypot(dx, dz);
                if (r <= 7.6 && r >= 3.0) {
                    this.set(x + dx, 1, z + dz, r > 6.9 ? "spruce_slab[type=bottom]" : "spruce_planks");
                }
            }
        }

        for (int i = 0; i < 8; i++) {
            double a = Math.PI * 2 * i / 8;
            int bx = x + (int)Math.round(Math.cos(a) * 5.6);
            int bz = z + (int)Math.round(Math.sin(a) * 5.6);
            if (i % 2 == 0) {
                String face = Math.abs(Math.cos(a)) > Math.abs(Math.sin(a)) ? (Math.cos(a) > 0 ? "west" : "east") : (Math.sin(a) > 0 ? "north" : "south");
                this.set(bx, 2, bz, stairs("spruce", face, false));
            } else {
                this.set(bx, 2, bz, "flowering_azalea");
            }
        }

        // trunk: 3x3 with roots spreading out
        for (int y = 1; y <= 10; y++) {
            for (int dx = -1; dx <= 1; dx++) {
                for (int dz = -1; dz <= 1; dz++) {
                    if (y > 7 && Math.abs(dx) + Math.abs(dz) == 2) {
                        continue;
                    }

                    this.set(x + dx, y, z + dz, "oak_wood");
                }
            }
        }

        int[][] roots = {{2, 0}, {-2, 0}, {0, 2}, {0, -2}, {2, 1}, {-2, -1}};
        for (int[] r : roots) {
            this.set(x + r[0], 1, z + r[1], "oak_wood");
            this.set(x + r[0], 2, z + r[1], h(21, r[0], r[1]) < 0.5 ? "oak_wood" : "air");
        }

        // branches and crown
        int[][] arms = {{5, 9, 1}, {-5, 10, 2}, {2, 11, -5}, {-1, 9, 5}, {4, 12, 4}, {-4, 12, -4}};
        for (int[] arm : arms) {
            int steps = 6;
            for (int k = 1; k <= steps; k++) {
                int bx = x + Math.round(arm[0] * k / (float)steps);
                int by = 8 + Math.round((arm[1] - 8) * k / (float)steps);
                int bz = z + Math.round(arm[2] * k / (float)steps);
                this.set(bx, by, bz, "oak_log[axis=" + (Math.abs(arm[0]) >= Math.abs(arm[2]) ? "x" : "z") + "]");
            }

            this.leafBall(x + arm[0], arm[1] + 1, z + arm[2], 3.6);
        }

        this.leafBall(x, 13, z, 5.2);
        // lanterns hanging from the crown on chains
        int[][] hang = {{4, 2}, {-4, -2}, {2, -4}, {-2, 4}};
        for (int[] hg : hang) {
            int hx = x + hg[0];
            int hz = z + hg[1];
            int top = 11;
            while (top > 5 && this.empty(hx, top, hz)) {
                top--;
            }

            for (int y = top - 1; y >= 6; y--) {
                if (!this.empty(hx, y, hz)) {
                    break;
                }

                this.set(hx, y, hz, y == 6 ? "lantern[hanging=true]" : "chain");
            }
        }
    }

    private void leafBall(int x, int y, int z, double r) {
        int ri = (int)Math.ceil(r);
        for (int dx = -ri; dx <= ri; dx++) {
            for (int dy = -ri / 2 - 1; dy <= ri / 2 + 1; dy++) {
                for (int dz = -ri; dz <= ri; dz++) {
                    double d = Math.sqrt(dx * dx + dy * dy * 2.2 + dz * dz);
                    if (d <= r - h(31, x + dx, z + dz * 7 + dy) * 1.2 && this.empty(x + dx, y + dy, z + dz)) {
                        this.set(x + dx, y + dy, z + dz, "oak_leaves[persistent=true]");
                    }
                }
            }
        }
    }

    /** The spawn: a raised spruce porch under a timber archway, steps down toward the oak. */
    private void porch(int x, int z) {
        this.fillBox(x - 4, 1, z - 2, x + 4, 1, z + 3, "spruce_planks");
        for (int dx = -4; dx <= 4; dx++) {
            this.set(x + dx, 1, z - 3, stairs("spruce", "south", false));
        }

        for (int s = -1; s <= 1; s += 2) {
            for (int y = 2; y <= 6; y++) {
                this.set(x + s * 4, y, z - 2, "stripped_spruce_log");
                this.set(x + s * 4, y, z + 3, "stripped_spruce_log");
            }

            this.set(x + s * 4, 2, z, "spruce_fence");
            this.set(x + s * 4, 2, z + 1, "spruce_fence");
        }

        // beam and a small gable roof
        this.fillBox(x - 5, 7, z - 2, x + 5, 7, z - 2, "dark_oak_log[axis=x]");
        this.fillBox(x - 5, 7, z + 3, x + 5, 7, z + 3, "dark_oak_log[axis=x]");
        for (int dz = -3; dz <= 4; dz++) {
            for (int dx = -5; dx <= 5; dx++) {
                int y = 8 + (5 - Math.abs(dx)) / 2;
                this.set(x + dx, y, z + dz, dx == 0 ? "dark_oak_slab[type=bottom]" : stairs("spruce", dx < 0 ? "east" : "west", false));
            }
        }

        this.set(x - 3, 6, z - 3, "lantern[hanging=true]");
        this.set(x + 3, 6, z - 3, "lantern[hanging=true]");
        this.set(x - 3, 2, z + 3, "barrel[facing=up]");
        this.set(x + 3, 2, z + 3, "barrel[facing=up]");
    }

    /** A small pond with stone edges and lily pads, where the old black discs were. */
    private void pond(int x, int z) {
        for (int dx = -6; dx <= 6; dx++) {
            for (int dz = -5; dz <= 5; dz++) {
                double r = Math.hypot(dx, dz * 1.2) - (4.2 + h(41, dx, dz) * 0.8);
                if (r < 0) {
                    this.set(x + dx, 0, z + dz, "water");
                    this.set(x + dx, -1, z + dz, r < -1.5 ? "water" : "mud");
                    this.set(x + dx, -2, z + dz, "mud");
                    if (h(43, dx, dz) < 0.08) {
                        this.set(x + dx, 1, z + dz, "lily_pad");
                    }
                } else if (r < 1.4) {
                    this.set(x + dx, 0, z + dz, h(45, dx, dz) < 0.5 ? "mossy_cobblestone" : "stone");
                    if (h(47, dx, dz) < 0.2) {
                        this.set(x + dx, 1, z + dz, "mossy_cobblestone_slab[type=bottom]");
                    }
                }
            }
        }

        // a short plank bridge over the middle
        for (int dz = -5; dz <= 5; dz++) {
            this.set(x, 1, z + dz, Math.abs(dz) == 5 ? "spruce_slab[type=bottom]" : "spruce_planks");
            this.set(x - 1, 2, z + dz, Math.abs(dz) <= 3 ? "spruce_fence" : "air");
            this.set(x + 1, 2, z + dz, Math.abs(dz) <= 3 ? "spruce_fence" : "air");
        }
    }

    /** A timber gazebo: a plank floor, posts, benches, a pyramid roof of spruce stairs. */
    private void gazebo(int x, int z) {
        this.fillBox(x - 3, 1, z - 3, x + 3, 1, z + 3, "spruce_planks");
        for (int[] c : new int[][]{{-3, -3}, {3, -3}, {-3, 3}, {3, 3}}) {
            for (int y = 2; y <= 5; y++) {
                this.set(x + c[0], y, z + c[1], "stripped_spruce_log");
            }
        }

        for (int k = 0; k <= 4; k++) {
            int y = 6 + k;
            int r = 5 - k;
            for (int dx = -r; dx <= r; dx++) {
                for (int dz = -r; dz <= r; dz++) {
                    if (Math.max(Math.abs(dx), Math.abs(dz)) != r) {
                        continue;
                    }

                    String face = Math.abs(dx) == r ? (dx < 0 ? "east" : "west") : (dz < 0 ? "south" : "north");
                    this.set(x + dx, y, z + dz, r == 0 ? "dark_oak_slab[type=bottom]" : stairs("spruce", face, false));
                }
            }
        }

        this.set(x, 5, z, "lantern[hanging=true]");
        for (int d = -2; d <= 2; d++) {
            this.set(x + d, 2, z - 2, stairs("spruce", "north", false));
            this.set(x + d, 2, z + 2, stairs("spruce", "south", false));
        }
    }

    /** A campfire circle with log benches. */
    private void campfire(int x, int z) {
        this.set(x, 1, z, "campfire[lit=true,signal_fire=false]");
        for (int dx = -1; dx <= 1; dx++) {
            for (int dz = -1; dz <= 1; dz++) {
                if (dx != 0 || dz != 0) {
                    this.set(x + dx, 0, z + dz, "stone");
                }
            }
        }

        this.fillBox(x - 1, 1, z - 3, x + 1, 1, z - 3, "stripped_oak_log[axis=x]");
        this.fillBox(x - 1, 1, z + 3, x + 1, 1, z + 3, "stripped_oak_log[axis=x]");
        this.fillBox(x - 3, 1, z - 1, x - 3, 1, z + 1, "stripped_oak_log[axis=z]");
        this.fillBox(x + 3, 1, z - 1, x + 3, 1, z + 1, "stripped_oak_log[axis=z]");
    }

    /** Two market stalls with red and white awnings, barrels and hay. */
    private void stalls(int x, int z) {
        for (int s = 0; s < 2; s++) {
            int sx = x + (s == 0 ? -3 : 3);
            for (int[] c : new int[][]{{-1, -1}, {1, -1}, {-1, 1}, {1, 1}}) {
                for (int y = 1; y <= 3; y++) {
                    this.set(sx + c[0], y, z + c[1], "spruce_fence");
                }
            }

            for (int dx = -1; dx <= 1; dx++) {
                for (int dz = -2; dz <= 1; dz++) {
                }
            }

            this.fillBox(sx - 1, 4, z - 2, sx + 1, 4, z + 1, "spruce_slab[type=bottom]");
            for (int dx = -1; dx <= 1; dx++) {
                for (int dz = -2; dz <= 1; dz++) {
                    this.set(sx + dx, 5, z + dz, (dx + dz + 10) % 2 == 0 ? "red_carpet" : "white_carpet");
                }
            }

            this.set(sx, 1, z, "barrel[facing=up]");
            this.set(sx - 1, 1, z + 2, "hay_block");
            this.set(sx + 1, 1, z + 2, "barrel[facing=up]");
        }
    }

    /** Trees, plants and anything loose: not ground. */
    private static boolean loose(String b) {
        if (b == null) {
            return true;
        }

        String n = b.indexOf('[') < 0 ? b : b.substring(0, b.indexOf('['));
        return n.equals("air") || n.endsWith("_leaves") || n.endsWith("_log") || n.endsWith("_wood") || n.endsWith("_sapling") || n.endsWith("_flower")
            || n.endsWith("grass") && !n.equals("grass_block") || n.endsWith("fern") || n.endsWith("_tulip") || n.endsWith("_petals") || n.endsWith("bush")
            || n.equals("vine") || n.equals("leaf_litter") || n.equals("poppy") || n.equals("dandelion") || n.equals("azure_bluet") || n.equals("oxeye_daisy")
            || n.equals("cornflower") || n.equals("allium") || n.equals("lily_of_the_valley") || n.equals("blue_orchid") || n.equals("peony") || n.equals("lilac")
            || n.equals("rose_bush") || n.equals("sunflower") || n.equals("wheat") || n.equals("snow") || n.equals("moss_carpet") || n.equals("brown_mushroom")
            || n.equals("red_mushroom") || n.equals("sweet_berry_bush") || n.equals("wildflowers") || n.equals("pink_petals") || n.equals("cactus") || n.equals("sugar_cane")
            || n.equals("bamboo") || n.equals("hanging_roots") || n.equals("glow_lichen") || n.endsWith("_carpet");
    }

    private static boolean tree(String b) {
        if (b == null) {
            return false;
        }

        String n = b.indexOf('[') < 0 ? b : b.substring(0, b.indexOf('['));
        return n.endsWith("_leaves") || n.endsWith("_log") || n.endsWith("_wood") || n.equals("vine") || n.equals("bee_nest");
    }

    private static long key(int x, int y, int z) {
        return (long)(x + 1024) << 42 | (long)(y + 1024) << 21 | (long)(z + 1024);
    }

    /** Relative y of the ground (not trees or plants) of a column. */
    private int ground(int x, int z) {
        for (int y = this.yHi; y >= this.yLo; y--) {
            String b = this.get(x, y, z);
            if (b != null && !loose(b)) {
                return y;
            }
        }

        return this.yLo;
    }

    /** Height (relative to the floor) of the highest block of a column, or 0. */
    private int top(int x, int z) {
        for (int y = this.yHi; y >= this.yLo; y--) {
            if (!this.empty(x, y, z)) {
                return y;
            }
        }

        return 0;
    }

    private static InputStream open() throws IOException {
        InputStream in = ClubSpawnDesign.class.getResourceAsStream("/lobbies/club_spawn.vrmap");
        if (in == null) {
            throw new IOException("lobbies/club_spawn.vrmap is missing from the jar");
        }

        return new GZIPInputStream(in, 1 << 16);
    }

    /** {sizeX, sizeY, sizeZ, originX, originY, originZ} of the stored map. */
    private static int[] dims() {
        try (DataInputStream d = new DataInputStream(open())) {
            d.readFully(new byte[6]);
            int[] out = new int[6];
            for (int i = 0; i < 6; i++) {
                out[i] = d.readInt();
            }

            return out;
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    private static int varint(DataInputStream d) throws IOException {
        int r = 0;
        int s = 0;
        while (true) {
            int c = d.readUnsignedByte();
            r |= (c & 0x7F) << s;
            s += 7;
            if (c < 0x80) {
                return r;
            }
        }
    }

    private void load() {
        try (DataInputStream d = new DataInputStream(open())) {
            d.readFully(new byte[6]);
            int sx = d.readInt();
            int sy = d.readInt();
            int sz = d.readInt();
            d.readInt();
            int oy = d.readInt();
            d.readInt();
            int n = d.readInt();
            String[] pal = new String[n];
            for (int i = 0; i < n; i++) {
                byte[] b = new byte[d.readUnsignedShort()];
                d.readFully(b);
                pal[i] = new String(b, StandardCharsets.UTF_8);
            }

            long total = (long)sx * sy * sz;
            long i = 0;
            int hx = sx / 2;
            int hz = sz / 2;
            while (i < total) {
                int run = varint(d);
                int v = varint(d);
                if (v != 0) {
                    for (long k = i; k < i + run; k++) {
                        int y = (int)(k % sy);
                        long col = k / sy;
                        int z = (int)(col % sz);
                        int x = (int)(col / sz);
                        this.set(x - hx, oy + y - GROUND, z - hz, pal[v]);
                    }
                }

                i += run;
            }
        } catch (IOException e) {
            throw new IllegalStateException("Could not read the Club Spawn map", e);
        }
    }

    @Override
    public String name() {
        return "Club Spawn";
    }
}
