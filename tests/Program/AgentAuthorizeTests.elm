module Program.AgentAuthorizeTests exposing (suite)

{-| End-to-end program tests for the /authorize device approval page.
-}

import Effect.Lamdera
import Effect.Test as Test
import Helpers.Simulation as Sim
import Test exposing (Test)
import Test.Html.Query as Query
import Test.Html.Selector exposing (text)


suite : Test
suite =
    Test.describe "Agent Authorize Page"
        [ Sim.start "shows expired message when visiting /authorize without a valid code"
            [ Test.connectFrontend 0
                (Effect.Lamdera.sessionIdFromString "session-authz-expired")
                "/authorize?code=INVALID-CODE"
                { width = 1920, height = 1080 }
                (\frontend ->
                    [ frontend.checkView 100
                        (Query.has [ text "This authorization link has expired" ])
                    ]
                )
            ]
            |> Test.toTest
        , Sim.start "shows sign-in prompt on /agent-keys when logged out"
            [ Test.connectFrontend 0
                (Effect.Lamdera.sessionIdFromString "session-keys-anon")
                "/agent-keys"
                { width = 1920, height = 1080 }
                (\frontend ->
                    [ frontend.checkView 100
                        (Query.has [ text "Sign In Required" ])
                    ]
                )
            ]
            |> Test.toTest
        ]
