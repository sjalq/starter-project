module Pages.Examples exposing (..)

import Components.Button
import Components.Card
import Components.GlslExample
import Components.Header
import Components.LineChart
import Html exposing (..)
import Html.Attributes as Attr
import Theme
import Types exposing (..)


init : FrontendModel -> ( FrontendModel, Cmd FrontendMsg )
init model =
    ( model, Cmd.none )


view : FrontendModel -> Theme.Colors -> Html FrontendMsg
view model colors =
    div [ Attr.style "background-color" colors.primaryBg, Attr.class "min-h-screen" ]
        [ div [ Attr.class "container mx-auto px-4 md:px-6 py-4 md:py-8" ]
            [ Components.Header.sectionHeader colors "Examples"
            , div [ Attr.class "space-y-6 md:space-y-8" ]
                [ viewPortFeedback model colors
                , Components.Card.withTitle colors
                    "Console Logger Example"
                    [ p [ Attr.class "mb-4 text-sm md:text-base", Attr.style "color" colors.primaryText ]
                        [ text "Send a message from Elm to JavaScript through a port." ]
                    , div [ Attr.class "w-full sm:w-auto" ]
                        [ Components.Button.primary colors (Just ConsoleLogClicked) "Log to Console" ]
                    , p [ Attr.class "mt-4 text-xs md:text-sm", Attr.style "color" colors.secondaryText ]
                        [ text "The message appears in your browser's developer console, and JavaScript replies through a port." ]
                    ]
                , Components.Card.withTitle colors
                    "Clipboard Example"
                    [ p [ Attr.class "mb-4 text-sm md:text-base", Attr.style "color" colors.primaryText ]
                        [ text "Copy text to the clipboard with the browser Clipboard API." ]
                    , div [ Attr.class "flex flex-col sm:flex-row gap-3 sm:gap-2" ]
                        [ Components.Button.success colors (Just (CopyToClipboard "Hello from Elm!")) "Copy \"Hello from Elm!\""
                        , Components.Button.success colors (Just (CopyToClipboard "https://lamdera.com")) "Copy Lamdera URL"
                        ]
                    , p [ Attr.class "mt-4 text-xs md:text-sm", Attr.style "color" colors.secondaryText ]
                        [ text "Paste anywhere (Ctrl+V or Cmd+V) to check the result." ]
                    ]
                , viewGraphingExampleCard model colors
                , viewGlslExampleCard model colors
                , Components.Card.withTitle colors
                    "LLM Agent Guide & Device Auth Demo"
                    [ p [ Attr.class "mb-3 text-sm md:text-base", Attr.style "color" colors.primaryText ]
                        [ text "This starter ships a complete, self-describing LLM agent guide and secure RFC 8628 device authorization loop." ]
                    , ul [ Attr.class "list-disc list-inside space-y-1 text-sm mb-4", Attr.style "color" colors.secondaryText ]
                        [ li [] [ text "POST /_r/agentGuide (and /llm_guide.md) serves the generated API guide" ]
                        , li [] [ text "POST /_r/agentRequestAuth + /authorize + POST /_r/agentPollAuth issues single-use Bearer tokens" ]
                        , li [] [ text "POST /_r/agentBoot, /_r/agentRead, and /_r/agentApply operate on per-user demo notes" ]
                        ]
                    , a
                        [ Attr.href "/agent-keys"
                        , Attr.class "inline-block underline text-sm font-medium"
                        , Attr.style "color" colors.primaryText
                        ]
                        [ text "Open Agent Keys & Demo Notes" ]
                    ]
                , Components.Card.withTitle colors
                    "How It Works"
                    [ p [ Attr.class "mb-4 text-sm md:text-base", Attr.style "color" colors.primaryText ]
                        [ text "This example demonstrates the elm-pkg-js standard for Lamdera:" ]
                    , ul [ Attr.class "list-disc list-inside space-y-2 text-sm md:text-base", Attr.style "color" colors.primaryText ]
                        [ li [] [ text "Port modules are defined in src/Ports/" ]
                        , li [] [ text "JavaScript handlers are in elm-pkg-js/" ]
                        , li [] [ text "elm-pkg-js-includes.js wires everything together" ]
                        , li [] [ text "lamdera live loads every file in elm-pkg-js/; production deploys use elm-pkg-js-includes.js" ]
                        ]
                    ]
                ]
            ]
        ]


viewPortFeedback : FrontendModel -> Theme.Colors -> Html FrontendMsg
viewPortFeedback model colors =
    case model.portFeedback of
        Just message ->
            div
                [ Attr.class "p-3 rounded text-sm"
                , Attr.style "background-color" colors.secondaryBg
                , Attr.style "color" colors.primaryText
                , Attr.style "border" ("1px solid " ++ colors.border)
                ]
                [ text ("Reply from JavaScript: " ++ message) ]

        Nothing ->
            text ""


viewGlslExampleCard : FrontendModel -> Theme.Colors -> Html FrontendMsg
viewGlslExampleCard model colors =
    Components.Card.withTitle colors
        "GLSL Shader Example (WebGL)"
        [ p [ Attr.class "mb-4 text-sm md:text-base", Attr.style "color" colors.primaryText ]
            [ text "Pure Elm WebGL shader compiled inline via [glsl| ... |] in src/Components/GlslExample.elm, driven by onAnimationFrameDelta only while on this page." ]
        , Components.GlslExample.view
            { timeSeconds = model.shaderTimeSeconds
            , isDark = model.preferences.darkMode
            , width = 680
            , height = 200
            }
        , div [ Attr.class "mt-4 flex items-center gap-3" ]
            [ Components.Button.secondary colors
                (Just ToggleShaderAnimation)
                (if model.shaderRunning then
                    "Pause Shader"

                 else
                    "Resume Shader"
                )
            , span [ Attr.class "text-xs font-mono", Attr.style "color" colors.secondaryText ]
                [ text ("t = " ++ String.fromInt (round model.shaderTimeSeconds) ++ "s") ]
            ]
        ]


viewGraphingExampleCard : FrontendModel -> Theme.Colors -> Html FrontendMsg
viewGraphingExampleCard model colors =
    let
        series =
            case model.exampleChartMetric of
                ThroughputMetric ->
                    { title = "Daily Requests (Synthetic Demo)"
                    , unit = "req"
                    , accent = "#3b82f6"
                    , points = sampleThroughputPoints
                    }

                LatencyMetric ->
                    { title = "P95 Latency (Synthetic Demo)"
                    , unit = "ms"
                    , accent = "#10b981"
                    , points = sampleLatencyPoints
                    }

        visiblePoints =
            case model.exampleChartRange of
                Last7Days ->
                    series.points |> List.drop (max 0 (List.length series.points - 7))

                Last14Days ->
                    series.points |> List.drop (max 0 (List.length series.points - 14))

                AllDays ->
                    series.points

        buttonFor isActive msg label =
            if isActive then
                Components.Button.primary colors (Just msg) label

            else
                Components.Button.secondary colors (Just msg) label
    in
    Components.Card.withTitle colors
        "Pure-Elm SVG Graphing Example"
        [ p [ Attr.class "mb-4 text-sm md:text-base", Attr.style "color" colors.primaryText ]
            [ text "Responsive SVG area/line chart in src/Components/LineChart.elm with gradient fill, gridlines, hover crosshair, and tooltip, zero JS charting libraries." ]
        , div [ Attr.class "flex flex-wrap items-center justify-between gap-3 mb-4" ]
            [ div [ Attr.class "flex gap-2" ]
                [ buttonFor (model.exampleChartMetric == ThroughputMetric) (ExampleChartMetricSelected ThroughputMetric) "Throughput"
                , buttonFor (model.exampleChartMetric == LatencyMetric) (ExampleChartMetricSelected LatencyMetric) "Latency"
                ]
            , div [ Attr.class "flex gap-2" ]
                [ buttonFor (model.exampleChartRange == Last7Days) (ExampleChartRangeSelected Last7Days) "7d"
                , buttonFor (model.exampleChartRange == Last14Days) (ExampleChartRangeSelected Last14Days) "14d"
                , buttonFor (model.exampleChartRange == AllDays) (ExampleChartRangeSelected AllDays) "All"
                ]
            ]
        , Components.LineChart.view
            { title = series.title
            , unit = series.unit
            , accentColor = series.accent
            , gradientId = "examples-line-chart-fill"
            , points = visiblePoints
            , hoveredIndex = model.exampleChartHoveredIndex
            , onHover = ExampleChartHovered
            , colors = colors
            }
        ]


sampleThroughputPoints : List Components.LineChart.DataPoint
sampleThroughputPoints =
    [ { label = "Day 1", value = 840 }
    , { label = "Day 2", value = 920 }
    , { label = "Day 3", value = 1050 }
    , { label = "Day 4", value = 980 }
    , { label = "Day 5", value = 1180 }
    , { label = "Day 6", value = 1310 }
    , { label = "Day 7", value = 1240 }
    , { label = "Day 8", value = 1420 }
    , { label = "Day 9", value = 1560 }
    , { label = "Day 10", value = 1490 }
    , { label = "Day 11", value = 1680 }
    , { label = "Day 12", value = 1790 }
    , { label = "Day 13", value = 1910 }
    , { label = "Day 14", value = 2050 }
    , { label = "Day 15", value = 1980 }
    , { label = "Day 16", value = 2140 }
    , { label = "Day 17", value = 2290 }
    , { label = "Day 18", value = 2410 }
    ]


sampleLatencyPoints : List Components.LineChart.DataPoint
sampleLatencyPoints =
    [ { label = "Day 1", value = 64 }
    , { label = "Day 2", value = 61 }
    , { label = "Day 3", value = 58 }
    , { label = "Day 4", value = 62 }
    , { label = "Day 5", value = 55 }
    , { label = "Day 6", value = 52 }
    , { label = "Day 7", value = 49 }
    , { label = "Day 8", value = 51 }
    , { label = "Day 9", value = 47 }
    , { label = "Day 10", value = 45 }
    , { label = "Day 11", value = 46 }
    , { label = "Day 12", value = 43 }
    , { label = "Day 13", value = 41 }
    , { label = "Day 14", value = 39 }
    , { label = "Day 15", value = 42 }
    , { label = "Day 16", value = 38 }
    , { label = "Day 17", value = 36 }
    , { label = "Day 18", value = 35 }
    ]
