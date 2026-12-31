import Foundation

/// A small task the learner solves by editing a program.
struct Exercise: Hashable {
    let title: String
    let task: String
    /// Runs, but does not solve the task yet.
    let starter: String
    let solution: String
    /// Shown one at a time, from a nudge to almost the answer.
    let hints: [String]
    let cases: [ExerciseCase]
    /// Words the solution must use, so the chapter's topic is really practised.
    /// Repeating a word means it must appear that many times.
    var requiredWords: [String] = []
}

struct ExerciseCase: Hashable {
    /// What the checker types when the program asks for INPUT.
    var inputs: [String] = []
    var expected: Expectation
}

enum Expectation: Hashable {
    /// The printed lines. Letter case, spaces and empty lines do not matter.
    case lines([String])
    /// Exactly `count` lines, each a whole number in `range`, and not all the same.
    case randomNumbers(count: Int, range: ClosedRange<Int>)
    /// Colors at points of the graphics screen.
    case pixels([PixelCheck])
}

struct PixelCheck: Hashable {
    let x: Int
    let y: Int
    let color: Int
}

extension Lesson {
    var exercise: Exercise { ExerciseCatalog.exercises[id]! }
    var exerciseFilename: String { String(format: "EXER%02d.BAS", chapter) }
}

enum ExerciseCatalog {
    static let exercises: [String: Exercise] = [
        "01-hello": Exercise(
            title: "Say goodbye",
            task: "The program says hello. Add a line so it also prints Goodbye!",
            starter: """
            ' Exercise 1: Say goodbye
            PRINT "Hello, BASIC!"
            ' Print Goodbye! on the next line

            """,
            solution: """
            PRINT "Hello, BASIC!"
            PRINT "Goodbye!"
            """,
            hints: [
                "Every PRINT writes one line. You need a second PRINT.",
                "Text goes between double quotes: PRINT \"Goodbye!\""
            ],
            cases: [ExerciseCase(expected: .lines(["Hello, BASIC!", "Goodbye!"]))]
        ),
        "02-variables": Exercise(
            title: "Eight legs",
            task: "Change the variables so the program prints: spider has 8 legs",
            starter: """
            ' Exercise 2: Eight legs
            PET$ = "cat"
            LEGS% = 4
            PRINT PET$; " has "; LEGS%; " legs"
            """,
            solution: """
            PET$ = "spider"
            LEGS% = 8
            PRINT PET$; " has "; LEGS%; " legs"
            """,
            hints: [
                "Leave the PRINT line alone. Only the stored values are wrong.",
                "PET$ holds text, so it needs quotes. LEGS% holds a number, so it does not."
            ],
            cases: [ExerciseCase(expected: .lines(["spider has 8 legs"]))],
            requiredWords: ["PET$", "LEGS%"]
        ),
        "03-math": Exercise(
            title: "Size of a room",
            task: "INPUT asks for the width and the length of a room. Print its area.",
            starter: """
            ' Exercise 3: Size of a room
            INPUT "Width"; W
            INPUT "Length"; L
            AREA = 0
            PRINT "Area: "; AREA
            """,
            solution: """
            INPUT "Width"; W
            INPUT "Length"; L
            AREA = W * L
            PRINT "Area: "; AREA
            """,
            hints: [
                "INPUT stores what you type in W and L. Use both of them.",
                "Area is width times length, and * means multiply."
            ],
            cases: [
                ExerciseCase(inputs: ["3", "4"], expected: .lines(["Area: 12"])),
                ExerciseCase(inputs: ["2.5", "6"], expected: .lines(["Area: 15"]))
            ]
        ),
        "04-if": Exercise(
            title: "Weather report",
            task: "Print Hot for 30 degrees or more, Cold below 10, and Nice for everything between.",
            starter: """
            ' Exercise 4: Weather report
            INPUT "Temperature"; T
            IF T >= 30 THEN
                PRINT "Hot"
            ELSE
                PRINT "Nice"
            END IF
            """,
            solution: """
            INPUT "Temperature"; T
            IF T >= 30 THEN
                PRINT "Hot"
            ELSEIF T < 10 THEN
                PRINT "Cold"
            ELSE
                PRINT "Nice"
            END IF
            """,
            hints: [
                "Hot and Nice already work. A third choice goes between them.",
                "ELSEIF tests another condition: ELSEIF T < 10 THEN"
            ],
            cases: [
                ExerciseCase(inputs: ["35"], expected: .lines(["Hot"])),
                ExerciseCase(inputs: ["30"], expected: .lines(["Hot"])),
                ExerciseCase(inputs: ["5"], expected: .lines(["Cold"])),
                ExerciseCase(inputs: ["10"], expected: .lines(["Nice"]))
            ],
            requiredWords: ["IF"]
        ),
        "05-for": Exercise(
            title: "Countdown",
            task: "Count down 5, 4, 3, 2, 1, one number per line, and then print Liftoff!",
            starter: """
            ' Exercise 5: Countdown
            FOR I% = 1 TO 5
                PRINT I%
            NEXT I%
            PRINT "Liftoff!"
            """,
            solution: """
            FOR I% = 5 TO 1 STEP -1
                PRINT I%
            NEXT I%
            PRINT "Liftoff!"
            """,
            hints: [
                "The loop counts up. Start it at 5 and end it at 1.",
                "FOR adds 1 each time unless you say otherwise. Add STEP -1 to the end of the line."
            ],
            cases: [ExerciseCase(expected: .lines(["5", "4", "3", "2", "1", "Liftoff!"]))],
            requiredWords: ["FOR"]
        ),
        "06-while": Exercise(
            title: "Saving up",
            task: "You save 10 coins every week. Print how many weeks it takes to reach the goal.",
            starter: """
            ' Exercise 6: Saving up
            INPUT "Goal"; GOAL
            COINS = 0
            WEEKS = 0
            WHILE COINS < GOAL
                COINS = COINS + 10
            WEND
            PRINT "Weeks: "; WEEKS
            """,
            solution: """
            INPUT "Goal"; GOAL
            COINS = 0
            WEEKS = 0
            WHILE COINS < GOAL
                COINS = COINS + 10
                WEEKS = WEEKS + 1
            WEND
            PRINT "Weeks: "; WEEKS
            """,
            hints: [
                "The coins grow inside the loop, but WEEKS never changes.",
                "Every trip through the loop is one week: WEEKS = WEEKS + 1"
            ],
            cases: [
                ExerciseCase(inputs: ["50"], expected: .lines(["Weeks: 5"])),
                ExerciseCase(inputs: ["75"], expected: .lines(["Weeks: 8"])),
                ExerciseCase(inputs: ["0"], expected: .lines(["Weeks: 0"]))
            ],
            requiredWords: ["WHILE"]
        ),
        "07-do": Exercise(
            title: "Adding machine",
            task: "Keep asking for numbers until the user types 0. Then print the total.",
            starter: """
            ' Exercise 7: Adding machine
            TOTAL = 0
            INPUT "Number (0 to stop)"; N
            TOTAL = TOTAL + N
            PRINT "Total: "; TOTAL
            """,
            solution: """
            TOTAL = 0
            DO
                INPUT "Number (0 to stop)"; N
                TOTAL = TOTAL + N
            LOOP UNTIL N = 0
            PRINT "Total: "; TOTAL
            """,
            hints: [
                "Two lines have to repeat: the INPUT and the addition. Put DO above them.",
                "End the loop with LOOP UNTIL N = 0. The PRINT stays outside."
            ],
            cases: [
                ExerciseCase(inputs: ["5", "7", "0"], expected: .lines(["Total: 12"])),
                ExerciseCase(inputs: ["1", "2", "3", "4", "0"], expected: .lines(["Total: 10"])),
                ExerciseCase(inputs: ["0"], expected: .lines(["Total: 0"]))
            ],
            requiredWords: ["DO", "LOOP"]
        ),
        "08-gosub": Exercise(
            title: "Frame the title",
            task: "The subroutine at 100 prints a row of stars. Use it again to put stars below the word MENU too.",
            starter: """
            ' Exercise 8: Frame the title
            GOSUB 100
            PRINT "MENU"
            END
            100 PRINT "**********"
            110 RETURN
            """,
            solution: """
            GOSUB 100
            PRINT "MENU"
            GOSUB 100
            END
            100 PRINT "**********"
            110 RETURN
            """,
            hints: [
                "You can call the same subroutine as often as you like.",
                "Add a second GOSUB 100 after PRINT \"MENU\" and before END."
            ],
            cases: [ExerciseCase(expected: .lines(["**********", "MENU", "**********"]))],
            requiredWords: ["GOSUB", "GOSUB"]
        ),
        "09-goto": Exercise(
            title: "Traffic light",
            task: "1 prints Red and 2 prints Yellow. Make 3 print Green.",
            starter: """
            ' Exercise 9: Traffic light
            INPUT "Light (1 to 3)"; N%
            ON N% GOSUB 100, 200
            END
            100 PRINT "Red"
            110 RETURN
            200 PRINT "Yellow"
            210 RETURN
            """,
            solution: """
            INPUT "Light (1 to 3)"; N%
            ON N% GOSUB 100, 200, 300
            END
            100 PRINT "Red"
            110 RETURN
            200 PRINT "Yellow"
            210 RETURN
            300 PRINT "Green"
            310 RETURN
            """,
            hints: [
                "ON picks the first, second or third line number from its list. The list has only two.",
                "Add 300 to the list, then write lines 300 PRINT \"Green\" and 310 RETURN."
            ],
            cases: [
                ExerciseCase(inputs: ["1"], expected: .lines(["Red"])),
                ExerciseCase(inputs: ["2"], expected: .lines(["Yellow"])),
                ExerciseCase(inputs: ["3"], expected: .lines(["Green"]))
            ],
            requiredWords: ["ON"]
        ),
        "10-data": Exercise(
            title: "Add the DATA",
            task: "Read all four numbers from DATA and print their sum.",
            starter: """
            ' Exercise 10: Add the DATA
            SUM = 0
            READ N
            SUM = SUM + N
            PRINT "Sum: "; SUM
            DATA 4, 8, 15, 16
            """,
            solution: """
            SUM = 0
            FOR I = 1 TO 4
                READ N
                SUM = SUM + N
            NEXT I
            PRINT "Sum: "; SUM
            DATA 4, 8, 15, 16
            """,
            hints: [
                "Each READ takes the next number. One READ is not enough.",
                "Put READ and the addition inside FOR I = 1 TO 4 ... NEXT I."
            ],
            cases: [ExerciseCase(expected: .lines(["Sum: 43"]))],
            requiredWords: ["READ", "DATA"]
        ),
        "11-arrays": Exercise(
            title: "Backwards",
            task: "The program stores four words in an array. Print them in reverse order.",
            starter: """
            ' Exercise 11: Backwards
            DIM WORD$(4)
            FOR I = 1 TO 4
                INPUT "Word"; WORD$(I)
            NEXT I
            FOR I = 1 TO 4
                PRINT WORD$(I)
            NEXT I
            """,
            solution: """
            DIM WORD$(4)
            FOR I = 1 TO 4
                INPUT "Word"; WORD$(I)
            NEXT I
            FOR I = 4 TO 1 STEP -1
                PRINT WORD$(I)
            NEXT I
            """,
            hints: [
                "Filling the array is fine. Look at the second loop.",
                "Count from 4 down to 1, as in the countdown: STEP -1"
            ],
            cases: [
                ExerciseCase(inputs: ["one", "two", "three", "four"], expected: .lines(["four", "three", "two", "one"])),
                ExerciseCase(inputs: ["A", "B", "C", "D"], expected: .lines(["D", "C", "B", "A"]))
            ],
            requiredWords: ["DIM"]
        ),
        "12-strings": Exercise(
            title: "Look inside a word",
            task: "Print the first letter, the last letter and the length of the word.",
            starter: """
            ' Exercise 12: Look inside a word
            INPUT "Word"; W$
            PRINT "First: "; LEFT$(W$, 1)
            PRINT "Last: "
            PRINT "Length: "
            """,
            solution: """
            INPUT "Word"; W$
            PRINT "First: "; LEFT$(W$, 1)
            PRINT "Last: "; RIGHT$(W$, 1)
            PRINT "Length: "; LEN(W$)
            """,
            hints: [
                "RIGHT$ works like LEFT$, but from the other end.",
                "LEN(W$) counts the characters."
            ],
            cases: [
                ExerciseCase(inputs: ["BASIC"], expected: .lines(["First: B", "Last: C", "Length: 5"])),
                ExerciseCase(inputs: ["torus!"], expected: .lines(["First: t", "Last: !", "Length: 6"]))
            ]
        ),
        "13-logic": Exercise(
            title: "Roller coaster",
            task: "Print Ride only if AGE is at least 10 and HEIGHT is at least 140. Otherwise print Wait.",
            starter: """
            ' Exercise 13: Roller coaster
            INPUT "Age"; AGE
            INPUT "Height in cm"; HEIGHT
            IF AGE >= 10 THEN
                PRINT "Ride"
            ELSE
                PRINT "Wait"
            END IF
            """,
            solution: """
            INPUT "Age"; AGE
            INPUT "Height in cm"; HEIGHT
            IF AGE >= 10 AND HEIGHT >= 140 THEN
                PRINT "Ride"
            ELSE
                PRINT "Wait"
            END IF
            """,
            hints: [
                "The program never looks at HEIGHT.",
                "Join two tests with AND: IF AGE >= 10 AND HEIGHT >= 140 THEN"
            ],
            cases: [
                ExerciseCase(inputs: ["12", "150"], expected: .lines(["Ride"])),
                ExerciseCase(inputs: ["12", "130"], expected: .lines(["Wait"])),
                ExerciseCase(inputs: ["8", "150"], expected: .lines(["Wait"])),
                ExerciseCase(inputs: ["10", "140"], expected: .lines(["Ride"]))
            ],
            requiredWords: ["AND"]
        ),
        "14-random": Exercise(
            title: "Fair dice",
            task: "Roll a die 30 times, one roll per line. This die shows 0 to 5. Make it show 1 to 6.",
            starter: """
            ' Exercise 14: Fair dice
            RANDOMIZE 7
            FOR I = 1 TO 30
                PRINT INT(RND * 6)
            NEXT I
            """,
            solution: """
            RANDOMIZE 7
            FOR I = 1 TO 30
                PRINT INT(RND * 6) + 1
            NEXT I
            """,
            hints: [
                "RND * 6 is always below 6, so INT gives 0, 1, 2, 3, 4 or 5.",
                "Move every result up by one: INT(RND * 6) + 1"
            ],
            cases: [ExerciseCase(expected: .randomNumbers(count: 30, range: 1...6))],
            requiredWords: ["RND"]
        ),
        "15-graphics": Exercise(
            title: "House and sun",
            task: "Fill the red box to make a house, then draw a yellow sun: a circle at (260, 40), radius 20, color 14.",
            starter: """
            ' Exercise 15: House and sun
            SCREEN 13
            CLS
            LINE (100, 80)-(200, 160), 4, B
            """,
            solution: """
            SCREEN 13
            CLS
            LINE (100, 80)-(200, 160), 4, BF
            CIRCLE (260, 40), 20, 14
            """,
            hints: [
                "B draws an empty box. BF draws a filled one.",
                "The circle needs a center, a radius and a color: CIRCLE (x, y), radius, color"
            ],
            cases: [ExerciseCase(expected: .pixels([
                PixelCheck(x: 100, y: 80, color: 4),
                PixelCheck(x: 150, y: 120, color: 4),
                PixelCheck(x: 280, y: 40, color: 14),
                PixelCheck(x: 240, y: 40, color: 14)
            ]))]
        ),
        "16-graphics-patterns": Exercise(
            title: "Color bars",
            task: "Draw 16 stripes, each 20 pixels wide, in colors 0 to 15 from left to right. Use a loop.",
            starter: """
            ' Exercise 16: Color bars
            SCREEN 13
            CLS
            I = 1
            LINE (I * 20, 0)-(I * 20 + 19, 199), I, BF
            """,
            solution: """
            SCREEN 13
            CLS
            FOR I = 0 TO 15
                LINE (I * 20, 0)-(I * 20 + 19, 199), I, BF
            NEXT I
            """,
            hints: [
                "The LINE already uses I for the place and the color. It only has to run 16 times.",
                "Replace I = 1 with FOR I = 0 TO 15 and close the loop with NEXT I."
            ],
            cases: [ExerciseCase(expected: .pixels((0...15).map {
                PixelCheck(x: $0 * 20 + 10, y: 100, color: $0)
            }))],
            requiredWords: ["FOR"]
        ),
        "17-procedures": Exercise(
            title: "Your own function",
            task: "Finish the function Triangle. The area of a triangle is width times height, divided by 2.",
            starter: """
            ' Exercise 17: Your own function
            INPUT "Width"; W
            INPUT "Height"; H
            PRINT "Area: "; Triangle(W, H)
            END

            FUNCTION Triangle (A, B)
                Triangle = 0
            END FUNCTION
            """,
            solution: """
            INPUT "Width"; W
            INPUT "Height"; H
            PRINT "Area: "; Triangle(W, H)
            END

            FUNCTION Triangle (A, B)
                Triangle = A * B / 2
            END FUNCTION
            """,
            hints: [
                "A function returns whatever you assign to its own name.",
                "Inside the function the two numbers are called A and B: Triangle = A * B / 2"
            ],
            cases: [
                ExerciseCase(inputs: ["6", "4"], expected: .lines(["Area: 12"])),
                ExerciseCase(inputs: ["5", "3"], expected: .lines(["Area: 7.5"]))
            ],
            requiredWords: ["FUNCTION"]
        )
    ]
}
