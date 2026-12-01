{-# LANGUAGE BangPatterns #-}

-- | Entity-count scaling: does the per-entity cost stay flat from 1 K to 4 M?
--
-- Matches the `scale-<n>` scenario in the Rust side. The question it answers is
-- whether any per-archetype overhead dominates at small counts, and whether the
-- working set falling out of L3 changes the slope at large ones.
--
-- A flat line is the good outcome. A rising line at large n means the benchmark
-- is measuring memory rather than the engine, which is worth knowing and worth
-- saying out loud.
module Main (main) where

import Control.Monad (replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)

import Dynamecs.SimdLanes

nRuns :: Int
nRuns = 5

-- | Repeat count scaled so every size does about the same total work.
repsFor :: Int -> Int
repsFor n = max 20 (min 2000 (200_000_000 `div` max 1 n))

-- The action is a proper loop: the repeat happens inside, and a lane is read
-- back afterwards so GHC cannot delete it. An earlier version measured 0.000
-- ns/entity because the join had been folded away entirely.
timeIt :: Int -> Int -> IO () -> IO Double
timeIt n reps act = do
  t0 <- Clock.getCurrentTime
  let loop !i | i >= reps = pure ()
               | otherwise = act >> loop (i + 1)
  loop 0
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral n

runOne :: Int -> IO Double
runOne n = do
  let reps = repsFor n
  a <- newArchN n 2
  fillVelN a 1.0
  -- one warm-up join, and a check that it did something
  joinSimdN a
  v0 <- readPosN a 0 0
  if v0 == 0.0
    then error ("scale-" ++ show n ++ ": warm-up join did nothing")
    else do
      let act = joinSimdN a
      ts <- replicateM nRuns (timeIt n reps act)
      pure (minimum ts)

main :: IO ()
main = do
  putStrLn "dynamecs, position += velocity, per-entity cost across sizes:"
  putStrLn ""
  printf "  %-10s %12s %10s\n" "entities" "ns/entity" "reps"
  mapM_
    ( \n -> do
        t <- runOne n
        printf "  %-10d %12.3f %10d\n" n (t :: Double) (repsFor n)
    )
    [1000, 10_000, 100_000, 1_000_000, 4_000_000, 16_000_000, 32_000_000, 64_000_000]
  putStrLn ""
  putStrLn "  A rising line at the largest sizes means the working set has left"
  putStrLn "  the cache and the benchmark is measuring memory, not the engine."
