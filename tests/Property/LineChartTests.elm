module Property.LineChartTests exposing (suite)

{-| Property tests for pure SVG chart coordinate and formatting helpers.
-}

import Components.LineChart as LineChart
import Expect
import Fuzz
import Test exposing (Test, describe, fuzz, test)


suite : Test
suite =
    describe "Components.LineChart"
        [ fuzz (Fuzz.floatRange 0.001 1000000) "niceMax is always >= rawMax" <|
            \raw ->
                LineChart.niceMax raw
                    |> Expect.atLeast raw
        , fuzz (Fuzz.intRange 2 50) "xForIndex is strictly increasing across point indices" <|
            \count ->
                let
                    xs =
                        List.range 0 (count - 1) |> List.map (LineChart.xForIndex count)

                    pairs =
                        List.map2 Tuple.pair xs (List.drop 1 xs)
                in
                List.all (\( a, b ) -> b > a) pairs
                    |> Expect.equal True
        , fuzz (Fuzz.floatRange 1 10000) "yForValue maps larger values to smaller SVG Y coordinates" <|
            \maxVal ->
                let
                    yLow =
                        LineChart.yForValue maxVal (maxVal * 0.25)

                    yHigh =
                        LineChart.yForValue maxVal (maxVal * 0.75)
                in
                (yHigh < yLow)
                    |> Expect.equal True
        , test "formatAbbreviatedNumber formats small, K, and M values cleanly" <|
            \_ ->
                [ LineChart.formatAbbreviatedNumber 0
                , LineChart.formatAbbreviatedNumber 42
                , LineChart.formatAbbreviatedNumber 1500
                , LineChart.formatAbbreviatedNumber 2400000
                ]
                    |> Expect.equal [ "0", "42", "1.5K", "2.4M" ]
        ]
