module Program.ExamplesVisualTests exposing (suite)

{-| Program tests verifying the GLSL shader and SVG graphing examples on /examples.
-}

import Effect.Lamdera
import Effect.Test as Test
import Helpers.Simulation as Sim
import Test exposing (Test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (text)
import Types exposing (..)


suite : Test
suite =
    Test.describe "Examples GLSL & Graphing"
        [ Sim.start "renders SVG graphing and GLSL shader cards and handles controls"
            [ Test.connectFrontend 0
                (Effect.Lamdera.sessionIdFromString "session-examples-viz")
                "/examples"
                { width = 1920, height = 1080 }
                (\frontend ->
                    [ frontend.checkView 100
                        (Query.has
                            [ text "Pure-Elm SVG Graphing Example"
                            , text "GLSL Shader Example (WebGL)"
                            , text "Pause Shader"
                            ]
                        )
                    , frontend.update 100 ToggleShaderAnimation
                    , frontend.update 100 (ExampleChartMetricSelected LatencyMetric)
                    , frontend.checkView 100
                        (Query.has
                            [ text "Resume Shader"
                            , text "P95 Latency (Synthetic Demo)"
                            ]
                        )
                    ]
                )
            ]
            |> Test.toTest
        ]
