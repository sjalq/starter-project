module Components.LineChart exposing
    ( Config
    , DataPoint
    , formatAbbreviatedNumber
    , niceMax
    , view
    , xForIndex
    , yForValue
    )

{-| Reusable pure-Elm SVG area/line chart component.

Demonstrates production SVG graphing patterns in Elm without JS charting
libraries:
  - Responsive `viewBox` with clean plot margins
  - `linearGradient` area fill (`polygon`) under a crisp `polyline`
  - Horizontal Y-axis gridlines with abbreviated numeric labels
  - Invisible per-point hover hit-columns (`rect`)
  - Vertical hover crosshair, highlighted point, and smart-positioned tooltip

-}

import Html exposing (Html)
import Html.Attributes as HtmlAttr
import Svg exposing (Svg)
import Svg.Attributes as SvgAttr
import Svg.Events as SvgEvents
import Theme


type alias DataPoint =
    { label : String
    , value : Float
    }


type alias Config msg =
    { title : String
    , unit : String
    , accentColor : String
    , gradientId : String
    , points : List DataPoint
    , hoveredIndex : Maybe Int
    , onHover : Maybe Int -> msg
    , colors : Theme.Colors
    }


viewBoxWidth : Float
viewBoxWidth =
    680


viewBoxHeight : Float
viewBoxHeight =
    260


padLeft : Float
padLeft =
    54


padRight : Float
padRight =
    20


padTop : Float
padTop =
    32


padBottom : Float
padBottom =
    34


plotWidth : Float
plotWidth =
    viewBoxWidth - padLeft - padRight


plotHeight : Float
plotHeight =
    viewBoxHeight - padTop - padBottom


{-| Map a 0-based point index onto the horizontal SVG plot range.
-}
xForIndex : Int -> Int -> Float
xForIndex totalCount index =
    if totalCount <= 1 then
        padLeft + plotWidth / 2

    else
        padLeft + (toFloat index / toFloat (totalCount - 1)) * plotWidth


{-| Map a numeric value onto the vertical SVG plot range (0 at bottom, maxVal at top).
-}
yForValue : Float -> Float -> Float
yForValue maxVal value =
    let
        safeMax =
            if maxVal <= 0 then
                1

            else
                maxVal

        clampedRatio =
            clamp 0 1 (value / safeMax)
    in
    padTop + plotHeight * (1 - clampedRatio)


{-| Round a raw maximum up to a clean human-friendly ceiling for axis gridlines.
-}
niceMax : Float -> Float
niceMax rawMax =
    if rawMax <= 0 then
        10

    else
        let
            magnitude =
                10 ^ toFloat (floor (logBase 10 rawMax))

            normalized =
                rawMax / magnitude

            step =
                if normalized <= 1.2 then
                    1.2

                else if normalized <= 1.5 then
                    1.5

                else if normalized <= 2 then
                    2

                else if normalized <= 2.5 then
                    2.5

                else if normalized <= 5 then
                    5

                else
                    10
        in
        step * magnitude


{-| Compact numeric formatting for axis ticks and tooltips (e.g. 1250 -> "1.3K").
-}
formatAbbreviatedNumber : Float -> String
formatAbbreviatedNumber value =
    let
        absVal =
            abs value

        sign =
            if value < 0 then
                "-"

            else
                ""
    in
    if absVal >= 1000000 then
        sign ++ formatOneDecimal (absVal / 1000000) ++ "M"

    else if absVal >= 1000 then
        sign ++ formatOneDecimal (absVal / 1000) ++ "K"

    else if absVal == toFloat (round absVal) then
        sign ++ String.fromInt (round absVal)

    else
        sign ++ formatOneDecimal absVal


formatOneDecimal : Float -> String
formatOneDecimal n =
    let
        tenths =
            round (n * 10)

        whole =
            tenths // 10

        frac =
            modBy 10 tenths
    in
    if frac == 0 then
        String.fromInt whole

    else
        String.fromInt whole ++ "." ++ String.fromInt frac


view : Config msg -> Html msg
view config =
    let
        count =
            List.length config.points

        rawMax =
            config.points
                |> List.map .value
                |> List.maximum
                |> Maybe.withDefault 0

        yMax =
            niceMax rawMax

        coords =
            List.indexedMap
                (\idx pt ->
                    ( xForIndex count idx
                    , yForValue yMax pt.value
                    )
                )
                config.points

        polylinePoints =
            coords
                |> List.map (\( x, y ) -> String.fromFloat x ++ "," ++ String.fromFloat y)
                |> String.join " "

        polygonPoints =
            case ( coords, List.reverse coords ) of
                ( ( firstX, _ ) :: _, ( lastX, _ ) :: _ ) ->
                    let
                        bottomY =
                            padTop + plotHeight
                    in
                    String.fromFloat firstX
                        ++ ","
                        ++ String.fromFloat bottomY
                        ++ " "
                        ++ polylinePoints
                        ++ " "
                        ++ String.fromFloat lastX
                        ++ ","
                        ++ String.fromFloat bottomY

                _ ->
                    ""
    in
    Svg.svg
        [ SvgAttr.viewBox ("0 0 " ++ String.fromFloat viewBoxWidth ++ " " ++ String.fromFloat viewBoxHeight)
        , SvgAttr.class "w-full h-auto select-none"
        , HtmlAttr.attribute "role" "img"
        , SvgEvents.onMouseOut (config.onHover Nothing)
        ]
        ([ Svg.defs []
            [ Svg.linearGradient
                [ SvgAttr.id config.gradientId
                , SvgAttr.x1 "0"
                , SvgAttr.y1 "0"
                , SvgAttr.x2 "0"
                , SvgAttr.y2 "1"
                ]
                [ Svg.stop [ SvgAttr.offset "0%", SvgAttr.stopColor config.accentColor, SvgAttr.stopOpacity "0.28" ] []
                , Svg.stop [ SvgAttr.offset "100%", SvgAttr.stopColor config.accentColor, SvgAttr.stopOpacity "0.02" ] []
                ]
            ]
         , Svg.text_
            [ SvgAttr.x (String.fromFloat padLeft)
            , SvgAttr.y "18"
            , SvgAttr.fill config.colors.secondaryText
            , SvgAttr.fontSize "12"
            , SvgAttr.fontWeight "600"
            ]
            [ Svg.text config.title ]
         ]
            ++ viewGridlines config.colors yMax
            ++ viewXAxisLabels config.colors count config.points
            ++ [ Svg.polygon
                    [ SvgAttr.points polygonPoints
                    , SvgAttr.fill ("url(#" ++ config.gradientId ++ ")")
                    ]
                    []
               , Svg.polyline
                    [ SvgAttr.points polylinePoints
                    , SvgAttr.fill "none"
                    , SvgAttr.stroke config.accentColor
                    , SvgAttr.strokeWidth "2.5"
                    , SvgAttr.strokeLinejoin "round"
                    , SvgAttr.strokeLinecap "round"
                    ]
                    []
               ]
            ++ viewDots config.accentColor coords
            ++ viewHoverTooltip config count yMax
            ++ viewHoverTargets config count
        )


viewGridlines : Theme.Colors -> Float -> List (Svg msg)
viewGridlines colors yMax =
    let
        fractions =
            [ 0, 0.25, 0.5, 0.75, 1 ]
    in
    List.map
        (\frac ->
            let
                val =
                    yMax * frac

                y =
                    yForValue yMax val
            in
            Svg.g []
                [ Svg.line
                    [ SvgAttr.x1 (String.fromFloat padLeft)
                    , SvgAttr.y1 (String.fromFloat y)
                    , SvgAttr.x2 (String.fromFloat (padLeft + plotWidth))
                    , SvgAttr.y2 (String.fromFloat y)
                    , SvgAttr.stroke colors.border
                    , SvgAttr.strokeWidth "1"
                    , SvgAttr.strokeDasharray "3,3"
                    ]
                    []
                , Svg.text_
                    [ SvgAttr.x (String.fromFloat (padLeft - 8))
                    , SvgAttr.y (String.fromFloat (y + 4))
                    , SvgAttr.textAnchor "end"
                    , SvgAttr.fill colors.secondaryText
                    , SvgAttr.fontSize "11"
                    ]
                    [ Svg.text (formatAbbreviatedNumber val) ]
                ]
        )
        fractions


viewXAxisLabels : Theme.Colors -> Int -> List DataPoint -> List (Svg msg)
viewXAxisLabels colors count points =
    let
        step =
            max 1 (count // 6)
    in
    points
        |> List.indexedMap Tuple.pair
        |> List.filterMap
            (\( idx, pt ) ->
                if modBy step idx == 0 || idx == count - 1 then
                    Just
                        (Svg.text_
                            [ SvgAttr.x (String.fromFloat (xForIndex count idx))
                            , SvgAttr.y (String.fromFloat (padTop + plotHeight + 20))
                            , SvgAttr.textAnchor "middle"
                            , SvgAttr.fill colors.secondaryText
                            , SvgAttr.fontSize "11"
                            ]
                            [ Svg.text pt.label ]
                        )

                else
                    Nothing
            )


viewDots : String -> List ( Float, Float ) -> List (Svg msg)
viewDots accentColor coords =
    List.map
        (\( x, y ) ->
            Svg.circle
                [ SvgAttr.cx (String.fromFloat x)
                , SvgAttr.cy (String.fromFloat y)
                , SvgAttr.r "3"
                , SvgAttr.fill accentColor
                ]
                []
        )
        coords


viewHoverTooltip : Config msg -> Int -> Float -> List (Svg msg)
viewHoverTooltip config count yMax =
    case config.hoveredIndex of
        Nothing ->
            []

        Just idx ->
            case config.points |> List.drop idx |> List.head of
                Nothing ->
                    []

                Just pt ->
                    let
                        x =
                            xForIndex count idx

                        y =
                            yForValue yMax pt.value

                        boxW =
                            132

                        boxH =
                            46

                        boxX =
                            if x + 12 + boxW > viewBoxWidth - padRight then
                                x - 12 - boxW

                            else
                                x + 12

                        boxY =
                            clamp padTop (padTop + plotHeight - boxH) (y - boxH / 2)

                        valueText =
                            if String.isEmpty config.unit then
                                formatAbbreviatedNumber pt.value

                            else
                                formatAbbreviatedNumber pt.value ++ " " ++ config.unit
                    in
                    [ Svg.g [ SvgAttr.style "pointer-events:none" ]
                        [ Svg.line
                            [ SvgAttr.x1 (String.fromFloat x)
                            , SvgAttr.y1 (String.fromFloat padTop)
                            , SvgAttr.x2 (String.fromFloat x)
                            , SvgAttr.y2 (String.fromFloat (padTop + plotHeight))
                            , SvgAttr.stroke config.accentColor
                            , SvgAttr.strokeWidth "1"
                            , SvgAttr.strokeDasharray "4,3"
                            ]
                            []
                        , Svg.circle
                            [ SvgAttr.cx (String.fromFloat x)
                            , SvgAttr.cy (String.fromFloat y)
                            , SvgAttr.r "5.5"
                            , SvgAttr.fill config.accentColor
                            , SvgAttr.stroke config.colors.primaryBg
                            , SvgAttr.strokeWidth "2"
                            ]
                            []
                        , Svg.rect
                            [ SvgAttr.x (String.fromFloat boxX)
                            , SvgAttr.y (String.fromFloat boxY)
                            , SvgAttr.width (String.fromFloat boxW)
                            , SvgAttr.height (String.fromFloat boxH)
                            , SvgAttr.rx "6"
                            , SvgAttr.fill config.colors.secondaryBg
                            , SvgAttr.stroke config.colors.border
                            , SvgAttr.strokeWidth "1"
                            ]
                            []
                        , Svg.text_
                            [ SvgAttr.x (String.fromFloat (boxX + 10))
                            , SvgAttr.y (String.fromFloat (boxY + 18))
                            , SvgAttr.fill config.colors.secondaryText
                            , SvgAttr.fontSize "11"
                            ]
                            [ Svg.text pt.label ]
                        , Svg.text_
                            [ SvgAttr.x (String.fromFloat (boxX + 10))
                            , SvgAttr.y (String.fromFloat (boxY + 35))
                            , SvgAttr.fill config.colors.primaryText
                            , SvgAttr.fontSize "13"
                            , SvgAttr.fontWeight "600"
                            ]
                            [ Svg.text valueText ]
                        ]
                    ]


viewHoverTargets : Config msg -> Int -> List (Svg msg)
viewHoverTargets config count =
    if count <= 0 then
        []

    else
        let
            slotWidth =
                plotWidth / toFloat (max 1 count)
        in
        List.range 0 (count - 1)
            |> List.map
                (\idx ->
                    let
                        cx =
                            xForIndex count idx

                        rectX =
                            max padLeft (cx - slotWidth / 2)
                    in
                    Svg.rect
                        [ SvgAttr.x (String.fromFloat rectX)
                        , SvgAttr.y (String.fromFloat padTop)
                        , SvgAttr.width (String.fromFloat slotWidth)
                        , SvgAttr.height (String.fromFloat plotHeight)
                        , SvgAttr.fill "transparent"
                        , SvgEvents.onMouseOver (config.onHover (Just idx))
                        ]
                        []
                )
