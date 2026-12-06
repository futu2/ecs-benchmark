{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @spawn@ scenario: build 10000 entities with @Position@ and @Velocity@
-- through the game-facing API, one entity at a time.
--
-- This is the control for @bulk-spawn@: the same world, built through the
-- per-entity constructor. olmecs has no batch spawn API above 'spawn' (the
-- lower-level 'insertMany' is a store operation the user does not write
-- against), so its bulk row is n/a rather than a different operation.
module Main (main) where

import Control.Monad (forM_, replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Generic)
data Velocity = Velocity !Float !Float deriving (Generic)

type World = DW.World '[Position, Velocity]

nEntity, nRuns :: Int
nEntity = 10000
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0) * 1e9

-- | @n@ entities, each with a position and a velocity, through the game API a
-- user writes: one tuple spawn covers both components in one call. An earlier
-- version spawned the position and inserted the velocity separately, inside a
-- per-entity 'runSystem' -- two constructor paths per entity where every other
-- column calls one. That measured the overhead of the split, not the cost of
-- the constructor, so the row was not comparable.
build :: IO World
build = do
  w <- DW.newWorld @World (nEntity * 2) nEntity
  DW.runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        DW.spawn (Position 0 0, Velocity (1 + fromIntegral i) 0.5) )
    w
  pure w

main :: IO ()
main = do
  w <- build
  ck <- DW.runSystem (DW.cfold (\acc (Position _ _) -> acc + (1 :: Int)) 0) w
  ts <- replicateM nRuns (timeIt (build >> pure ()))
  printf "  spawn %6.3f ns/entity  (hits=%d, checksum=%d)\n"
    (minimum ts / fromIntegral nEntity :: Double) nEntity ck
  putStrLn "  bulk-spawn n/a (no batch spawn API above the per-entity constructor)"