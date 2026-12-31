import Foundation

/// An original program written for TabletBasic, in the spirit of the torus demos that made people
/// fall in love with BASIC graphics. It shares no code with Microsoft's TORUS.BAS.
extension GraphicsPrograms {
    static let torus = SampleProgram(
        id: "82-torus",
        filename: "TORUS.BAS",
        title: "Spinning Torus",
        category: .graphics,
        description: "A shaded 3D donut. The tiles are drawn once, then PALETTE makes the colors flow around the ring.",
        smokeTestMarker: "Torus complete",
        code: """
        ' TORUS.BAS - A 3D donut that moves without redrawing
        '
        ' 1. Cut a torus into tiles and rotate every corner.
        ' 2. Paint the tiles from the farthest to the nearest.
        ' 3. Rotate the PALETTE, so the colors run around the ring.
        '
        ' Change the numbers below and run it again!
        CONST RING = 36        ' tiles around the ring
        CONST TUBE = 18        ' tiles around the tube
        CONST FAT = .42        ' thickness of the tube (0.1 to 0.9)
        CONST TILT = 1.05      ' how far the ring leans toward you
        CONST TURN = .45       ' how far the ring leans sideways
        CONST BANDS = 3        ' rainbow repeats around the ring
        CONST FRAMES = 240     ' animation length (press Q to stop)

        CONST PI = 3.141593
        CONST HUES = 36        ' rainbow steps
        CONST SHADES = 6       ' brightness steps for each hue
        CONST FIRST = 16       ' first palette entry we use

        TYPE Corner
            X AS SINGLE        ' position on the screen
            Y AS SINGLE
            Z AS SINGLE        ' distance toward the viewer
        END TYPE

        TYPE Tile
            R AS INTEGER       ' place around the ring
            T AS INTEGER       ' place around the tube
            Z AS SINGLE        ' average distance
            INK AS INTEGER     ' palette entry
        END TYPE

        DIM SHARED P(RING, TUBE) AS Corner
        DIM SHARED TILES(RING * TUBE) AS Tile
        DIM SHARED ORDER%(RING * TUBE)
        DIM SHARED ROWLEFT(199), ROWRIGHT(199), TOP, BOTTOM

        SCREEN 13
        SetColors 0
        BuildCorners
        BuildTiles
        SortTiles 1, RING * TUBE

        FOR I = 1 TO RING * TUBE
            DrawTile ORDER%(I)
        NEXT I

        FOR FRAME = 1 TO FRAMES
            SetColors FRAME
            IF UCASE$(INKEY$) = "Q" THEN EXIT FOR
            SLEEP .03
        NEXT FRAME
        PRINT "Torus complete"
        END

        ' Rotate every corner of the grid and add perspective.
        SUB BuildCorners
            FOR R = 0 TO RING
                FOR T = 0 TO TUBE
                    A = 2 * PI * R / RING
                    B = 2 * PI * T / TUBE
                    X = (1 + FAT * COS(B)) * COS(A)
                    Y = (1 + FAT * COS(B)) * SIN(A)
                    Z = FAT * SIN(B)
                    ' Lean toward the viewer
                    Y2 = Y * COS(TILT) - Z * SIN(TILT)
                    Z2 = Y * SIN(TILT) + Z * COS(TILT)
                    ' Lean sideways
                    X3 = X * COS(TURN) - Y2 * SIN(TURN)
                    Y3 = X * SIN(TURN) + Y2 * COS(TURN)
                    ' Near things look bigger
                    SIZE = 360 / (5 - Z2)
                    P(R, T).X = 160 + X3 * SIZE
                    P(R, T).Y = 100 - Y3 * SIZE
                    P(R, T).Z = Z2
                NEXT T
            NEXT R
        END SUB

        ' Give every tile a distance, a hue and a brightness.
        SUB BuildTiles
            N = 0
            FOR R = 0 TO RING - 1
                FOR T = 0 TO TUBE - 1
                    N = N + 1
                    TILES(N).R = R
                    TILES(N).T = T
                    TILES(N).Z = (P(R, T).Z + P(R + 1, T).Z + P(R, T + 1).Z + P(R + 1, T + 1).Z) / 4
                    ' The light comes from the viewer's upper left
                    A = 2 * PI * (R + .5) / RING
                    B = 2 * PI * (T + .5) / TUBE
                    NY = COS(B) * SIN(A) * COS(TILT) - SIN(B) * SIN(TILT)
                    NZ = COS(B) * SIN(A) * SIN(TILT) + SIN(B) * COS(TILT)
                    NX = COS(B) * COS(A) * COS(TURN) - NY * SIN(TURN)
                    NY = COS(B) * COS(A) * SIN(TURN) + NY * COS(TURN)
                    LIGHT = .75 * NZ + .5 * NY - .35 * NX
                    SHADE = INT(1 + LIGHT * SHADES)
                    IF SHADE < 0 THEN SHADE = 0
                    IF SHADE > SHADES - 1 THEN SHADE = SHADES - 1
                    HUE = INT(R * HUES * BANDS / RING) MOD HUES
                    TILES(N).INK = FIRST + HUE * SHADES + SHADE
                    ORDER%(N) = N
                NEXT T
            NEXT R
        END SUB

        ' Quicksort: farthest tiles first, so near ones cover them.
        SUB SortTiles (LOW, HIGH)
            IF LOW >= HIGH THEN EXIT SUB
            MIDDLE = TILES(ORDER%((LOW + HIGH) \\ 2)).Z
            I = LOW
            J = HIGH
            DO
                DO WHILE TILES(ORDER%(I)).Z < MIDDLE: I = I + 1: LOOP
                DO WHILE TILES(ORDER%(J)).Z > MIDDLE: J = J - 1: LOOP
                IF I <= J THEN
                    SWAP ORDER%(I), ORDER%(J)
                    I = I + 1
                    J = J - 1
                END IF
            LOOP UNTIL I > J
            SortTiles LOW, J
            SortTiles I, HIGH
        END SUB

        ' Fill one tile row by row, from its left edge to its right edge.
        SUB DrawTile (N)
            R = TILES(N).R
            T = TILES(N).T
            TOP = 199
            BOTTOM = 0
            FOR Y = 0 TO 199
                ROWLEFT(Y) = 319
                ROWRIGHT(Y) = 0
            NEXT Y
            Edge P(R, T).X, P(R, T).Y, P(R + 1, T).X, P(R + 1, T).Y
            Edge P(R + 1, T).X, P(R + 1, T).Y, P(R + 1, T + 1).X, P(R + 1, T + 1).Y
            Edge P(R + 1, T + 1).X, P(R + 1, T + 1).Y, P(R, T + 1).X, P(R, T + 1).Y
            Edge P(R, T + 1).X, P(R, T + 1).Y, P(R, T).X, P(R, T).Y
            FOR Y = TOP TO BOTTOM
                LINE (ROWLEFT(Y), Y)-(ROWRIGHT(Y), Y), TILES(N).INK
            NEXT Y
        END SUB

        ' Walk along one side of a tile and remember how far it reaches.
        SUB Edge (X1, Y1, X2, Y2)
            STEPS = INT(ABS(X2 - X1) + ABS(Y2 - Y1)) + 1
            FOR S = 0 TO STEPS
                X% = X1 + (X2 - X1) * S / STEPS
                Y% = Y1 + (Y2 - Y1) * S / STEPS
                IF Y% >= 0 AND Y% <= 199 THEN
                    IF X% < ROWLEFT(Y%) THEN ROWLEFT(Y%) = X%
                    IF X% > ROWRIGHT(Y%) THEN ROWRIGHT(Y%) = X%
                    IF Y% < TOP THEN TOP = Y%
                    IF Y% > BOTTOM THEN BOTTOM = Y%
                END IF
            NEXT S
        END SUB

        ' Fill the palette with a rainbow that starts at SHIFT.
        SUB SetColors (SHIFT)
            FOR H = 0 TO HUES - 1
                ANGLE = 2 * PI * ((H + SHIFT) MOD HUES) / HUES
                RED = 31 + 31 * COS(ANGLE)
                GREEN = 31 + 31 * COS(ANGLE - 2 * PI / 3)
                BLUE = 31 + 31 * COS(ANGLE + 2 * PI / 3)
                FOR S = 0 TO SHADES - 1
                    K = .25 + .75 * S / (SHADES - 1)
                    PALETTE FIRST + H * SHADES + S, 65536 * INT(BLUE * K) + 256 * INT(GREEN * K) + INT(RED * K)
                NEXT S
            NEXT H
        END SUB
        """
    )
}
