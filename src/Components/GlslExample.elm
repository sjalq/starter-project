module Components.GlslExample exposing (Config, view)

{-| Minimal WebGL + GLSL shader example using `elm-explorations/webgl`.

Renders an animated wave-interference gradient on a full-canvas quad.
Drive `timeSeconds` from `Effect.Browser.Events.onAnimationFrameDelta` only
when this view is visible (see `Frontend.subscriptions`).

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Math.Vector2 as Vec2 exposing (Vec2)
import Math.Vector3 as Vec3 exposing (Vec3)
import WebGL


type alias Config =
    { timeSeconds : Float
    , isDark : Bool
    , width : Int
    , height : Int
    }


type alias Vertex =
    { position : Vec2
    }


type alias Uniforms =
    { uTime : Float
    , uColorA : Vec3
    , uColorB : Vec3
    , uColorC : Vec3
    }


type alias Varyings =
    { vUv : Vec2
    }


view : Config -> Html msg
view config =
    let
        ( colorA, colorB, colorC ) =
            if config.isDark then
                ( Vec3.vec3 0.08 0.14 0.28
                , Vec3.vec3 0.14 0.48 0.78
                , Vec3.vec3 0.45 0.25 0.72
                )

            else
                ( Vec3.vec3 0.85 0.92 0.99
                , Vec3.vec3 0.25 0.56 0.88
                , Vec3.vec3 0.52 0.36 0.84
                )
    in
    WebGL.toHtml
        [ Attr.width config.width
        , Attr.height config.height
        , Attr.class "w-full rounded-lg block"
        , Attr.style "height" "200px"
        , Attr.attribute "aria-label" "Interactive GLSL WebGL shader demo"
        ]
        [ WebGL.entity
            vertexShader
            fragmentShader
            quadMesh
            { uTime = config.timeSeconds
            , uColorA = colorA
            , uColorB = colorB
            , uColorC = colorC
            }
        ]


quadMesh : WebGL.Mesh Vertex
quadMesh =
    WebGL.triangles
        [ ( Vertex (Vec2.vec2 -1 -1)
          , Vertex (Vec2.vec2 1 -1)
          , Vertex (Vec2.vec2 1 1)
          )
        , ( Vertex (Vec2.vec2 -1 -1)
          , Vertex (Vec2.vec2 1 1)
          , Vertex (Vec2.vec2 -1 1)
          )
        ]


vertexShader : WebGL.Shader Vertex Uniforms Varyings
vertexShader =
    [glsl|
        attribute vec2 position;
        varying vec2 vUv;

        void main() {
            vUv = position * 0.5 + 0.5;
            gl_Position = vec4(position, 0.0, 1.0);
        }
    |]


fragmentShader : WebGL.Shader {} Uniforms Varyings
fragmentShader =
    [glsl|
        precision mediump float;

        uniform float uTime;
        uniform vec3 uColorA;
        uniform vec3 uColorB;
        uniform vec3 uColorC;
        varying vec2 vUv;

        void main() {
            float wave1 = sin(vUv.x * 6.0 + uTime * 1.4) * 0.5 + 0.5;
            float wave2 = cos(vUv.y * 5.0 - uTime * 1.1 + vUv.x * 2.5) * 0.5 + 0.5;
            float ripple = sin(length(vUv - vec2(0.5)) * 10.0 - uTime * 1.8) * 0.5 + 0.5;
            vec3 base = mix(uColorA, uColorB, wave1 * 0.65 + wave2 * 0.35);
            vec3 finalColor = mix(base, uColorC, ripple * 0.45);
            gl_FragColor = vec4(finalColor, 1.0);
        }
    |]
