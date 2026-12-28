// Run the rasterizer with automatic hinting disabled. Coordinates in 26.6
// pixels let the independent test compare moved and untouched points.
#include <stdio.h>
#include <stdlib.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_MODULE_H

#define CHECK(f) do { FT_Error err = (f); if (err) { \
    fprintf(stderr, "%s failed (%d)\n", #f, err); return 1; } } while (0)

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    FT_Library library;
    FT_Face face;
    CHECK(FT_Init_FreeType(&library));
    FT_UInt version = 35; // classic grid fitting on both axes
    CHECK(FT_Property_Set(library, "truetype", "interpreter-version", &version));
    CHECK(FT_New_Face(library, argv[1], 0, &face));
    FT_UInt glyph = FT_Get_Char_Index(face, strtoul(argv[2], NULL, 10));
    if (!glyph) return 3;
    for (int i = 3; i < argc; i++) {
        FT_UInt size = (FT_UInt)strtoul(argv[i], NULL, 10);
        CHECK(FT_Set_Pixel_Sizes(face, 0, size));
        for (int hinted = 0; hinted <= 1; hinted++) {
            FT_Int32 flags = FT_LOAD_NO_AUTOHINT | FT_LOAD_PEDANTIC | FT_LOAD_NO_BITMAP | FT_LOAD_TARGET_MONO;
            if (!hinted) flags |= FT_LOAD_NO_HINTING;
            CHECK(FT_Load_Glyph(face, glyph, flags));
            FT_Outline outline = face->glyph->outline;
            printf("%u %d", size, hinted);
            for (int j = 0; j < outline.n_points; j++) {
                printf(" %ld,%ld", (long)outline.points[j].x, (long)outline.points[j].y);
            }
            putchar('\n');
            CHECK(FT_Render_Glyph(face->glyph, FT_RENDER_MODE_MONO));
        }
    }
    CHECK(FT_Done_Face(face));
    CHECK(FT_Done_FreeType(library));
    return 0;
}
