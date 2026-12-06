{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @structural@ scenario on the game-facing API.
--
-- 10000 entities all have Position; the first 1000 also get Velocity in the
-- timed cycle, then lose it. That is the component add/remove path: insert into
-- (or swap-remove from) a store, and for archetype engines a move between
-- tables. Reported per entity per cycle, like lifecycle.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Eq, Show, Generic)
data Velocity = Velocity !Float !Float deriving (Eq, Show, Generic)

type World = DW.World '[Position, Velocity]

worldSize, hits, reps, nRuns :: Int
worldSize = 10000
hits = 1000
reps = 200
nRuns = 8

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral visited

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- DW.newWorld @World (worldSize * 2) worldSize
  es <- replicateM worldSize (DW.runSystem (DW.spawn (Position 0 0)) w)
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let first = take hits es
  let cycle = DW.runSystem
        ( do
            forM_ first $ \e -> DW.insertC e (Velocity 1 0.5)
            forM_ first (DW.deleteC @World @Velocity)
        )
        w
  cycle
  ts <- replicateM nRuns (timeIt hits cycle)
  -- validate the add/remove pair: after one add there must be hits Velocity
  DW.runSystem (forM_ first $ \e -> DW.insertC e (Velocity 1 0.5)) w
  ck <- DW.runSystem (DW.cfold (\acc (Velocity _ _) -> acc + (1 :: Int)) 0) w
  DW.runSystem (forM_ first (DW.deleteC @World @Velocity)) w
  let upd = minimum ts * fromIntegral hits
  printf "  structural %6.3f ns/entity/cycle  (hits=%d, build=%.0f, update=%.0f, checksum=%d)\n"
    (minimum ts :: Double) hits bld upd ck
  putStrLn "  reference (RESULTS.md, specs 0.20): structural 3.320"
