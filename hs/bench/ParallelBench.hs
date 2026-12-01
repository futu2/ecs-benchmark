{-# LANGUAGE BangPatterns #-}

-- | Parallel iteration: does splitting the entity range across cores help, and
-- where does it stop helping?
--
-- Matches the `parallel-100` scenario on the Rust side: one million entities,
-- `position += velocity` over all of them, split into contiguous chunks.
--
-- The interesting result is not the best speedup but the ceiling. Earlier
-- measurements on this machine put the peak at 4 cores (2.4x) and saw it *drop*
-- at 12, with 300 GB/s of bandwidth at 4 cores — the same shape a memory-bound
-- kernel has. If that reproduces, the conclusion is that parallel ECS iteration
-- is bandwidth-bound and no framework wins there.
module Main (main) where

import Control.Concurrent (forkIO, getNumCapabilities, newEmptyMVar, putMVar, takeMVar)
import Control.Monad (replicateM, forM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)
import GHC.Conc (getNumProcessors)

import Dynamecs.SimdLanes

nEntity, reps, nRuns :: Int
nEntity = 1_000_000
reps = 50
nRuns = 5

-- | Time one parallel setting: `n` chunks over `n` capabilities.
-- The action is repeated `reps` times inside the timed region. An earlier
-- version ran it once and divided by `reps`, which reported 0.005 ns/entity for
-- a million entities — the impossible number that revealed the bug.
timeIt :: Int -> IO () -> IO Double
timeIt n act = do
  t0 <- Clock.getCurrentTime
  let loop !i | i >= reps = pure ()
               | otherwise = act >> loop (i + 1)
  loop 0
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral n

-- | Split @[0, nEntity)@ into @k@ contiguous ranges and run them concurrently.
--
-- `joinSimdRange` is what makes this possible: it takes an explicit @[start,
-- end)@, so the ranges can be handed to separate Haskell threads without any
-- shared mutable state other than the two arrays, which are disjoint by
-- construction.
--
-- Each thread signals an MVar when it finishes, and the caller waits on all of
-- them. Without that wait the timing would measure only thread creation — the
-- first version of this file did exactly that and reported impossible speedups.
runParallel :: Int -> ArchN -> IO ()
runParallel k a = do
  let per = nEntity `div` k
      ranges =
        [ (i * per, if i == k - 1 then nEntity else (i + 1) * per)
        | i <- [0 .. k - 1]
        ]
  dones <- forM ranges $ \(s, e) -> do
    done <- newEmptyMVar
    _ <- forkIO (joinSimdRange a s e >> putMVar done ())
    pure done
  mapM_ takeMVar dones

main :: IO ()
main = do
  caps <- getNumCapabilities
  procs <- getNumProcessors
  printf "dynamecs parallel: %d entities, %d capabilities, %d processors\n\n"
    nEntity caps procs

  a <- newArchN nEntity 2
  fillVelN a 1.0
  -- check the serial path first
  joinSimdN a
  v0 <- readPosN a 0 0
  printf "serial warm-up check: first position = %.1f\n\n" (v0 :: Float)

  printf "  %-8s %12s %10s\n" "chunks" "ns/entity" "speedup"
  -- Start from 1 (serial) so every row has a baseline to compare against.
  serial <- do
    ts <- replicateM nRuns (timeIt nEntity (joinSimdN a))
    pure (minimum ts)
  printf "  %-8d %12.3f %10s\n" (1 :: Int) (serial :: Double) ("1.00x" :: String)

  mapM_
    ( \k -> do
        ts <- replicateM nRuns (timeIt nEntity (runParallel k a))
        let t = minimum ts
        printf "  %-8d %12.3f %9.2fx\n" k (t :: Double) (serial / t :: Double)
    )
    [2, 4, 6, 8, 12]

  putStrLn ""
  putStrLn "  Speedup that falls off as chunks grow means memory bandwidth,"
  putStrLn "  not core count, is the limit. Compare the Rust side's"
  putStrLn "  parallel-100 rows for the same shape."
