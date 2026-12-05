{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @lifecycle@ scenario for apecs 0.10.1, tuned.
--
-- See @SparseBench.hs@ for the rationale. Both components sit in 'UCache'
-- stores sized for the whole id space the cycle can reach (10000 spawned plus
-- 500 respawned, so 16384). That keeps @newEntity@ / @destroy@ as a tag write
-- plus a vector write instead of an @IntMap@ insert / delete.
--
-- One semantic difference from olmecs and the Rust ECSs is worth stating: apecs
-- has no entity-id free list. @newEntity@ always takes the next id from its
-- counter, so the "respawn 5%" below grows the id space instead of reusing the
-- ids freed by @destroy@. That is apecs' design, not a shortcut here: there is
-- no API to return an id, and @destroy@ only clears components.
module Main (main) where

import Apecs
import Control.Monad (forM, forM_, replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import Text.Printf (printf)

newtype Scalar = Scalar Float deriving (Show)
newtype instance U.Vector Scalar = V_Scalar (U.Vector Float)
newtype instance U.MVector s Scalar = MV_Scalar (U.MVector s Float)
deriving newtype instance GM.MVector U.MVector Scalar
deriving newtype instance G.Vector U.Vector Scalar
instance U.Unbox Scalar
instance Component Scalar where type Storage Scalar = UCache 16384 (Map Scalar)

newtype Player = Player Bool deriving (Show)
newtype instance U.Vector Player = V_Player (U.Vector Bool)
newtype instance U.MVector s Player = MV_Player (U.MVector s Bool)
deriving newtype instance GM.MVector U.MVector Player
deriving newtype instance G.Vector U.Vector Player
instance U.Unbox Player
instance Component Player where type Storage Player = UCache 16384 (Map Player)

makeWorld "World" [''Scalar, ''Player]

nEntity, reps, nRuns :: Int
nEntity = 10000
reps = 20
nRuns = 5

timeIt :: IO a -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  _ <- act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

runCycle :: IO ()
runCycle = do
  w <- initWorld
  es <- runSystem
    ( forM [0 .. nEntity - 1] $ \i ->
        if i `mod` 2 == 0
          then newEntity (Scalar (fromIntegral i), Player True)
          else newEntity (Scalar (fromIntegral i))
    )
    w
  -- apecs destroys components one at a time, so a whole-entity despawn is two
  -- calls; both are safe on an entity that lacks the component.
  runSystem
    ( forM_ (take (nEntity `div` 10) es) $ \e -> do
        destroy e (Proxy @Scalar)
        destroy e (Proxy @Player)
    )
    w
  runSystem
    ( forM_ [nEntity .. nEntity + nEntity `div` 20 - 1] $ \i ->
        newEntity_ (Scalar (fromIntegral i))
    )
    w
  n <- runSystem (cfold (\acc (Scalar _) -> acc + (1 :: Int)) 0) w
  if n == nEntity - nEntity `div` 10 + nEntity `div` 20
    then pure ()
    else error ("lifecycle: unexpected live count " ++ show n)

main :: IO ()
main = do
  runCycle
  printf "entities: %d spawned, %d despawned, %d respawned per cycle\n"
    nEntity (nEntity `div` 10) (nEntity `div` 20)
  ts <- replicateM nRuns (timeIt (replicateM reps runCycle))
  printf "  lifecycle: %6.2f ns/entity/cycle  (ck=%d)\n"
    (minimum ts :: Double) (nEntity - nEntity `div` 10 + nEntity `div` 20 :: Int)
