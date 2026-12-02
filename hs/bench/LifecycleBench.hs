{-# LANGUAGE BangPatterns #-}

-- | The @lifecycle@ scenario: spawn, despawn, respawn churn.
--
-- Reports nanoseconds per entity in one full cycle, matching the Rust driver so
-- the numbers line up with hecs (36.60 ns/entity/cycle in
-- results/RESULTS.md).
--
-- dynamecs' equivalent of "spawn an entity with pos+vel" is to insert into both
-- component stores; "despawn" is to delete from them. That is what the sparse
-- set provides, and it is the honest counterpart to hecs' spawn/despawn.
module Main (main) where

import Control.Monad (replicateM, replicateM_)
import Data.List (minimum)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import qualified Data.Vector.Unboxed as U
import Text.Printf (printf)

import Dynamecs.Store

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

-- | One full cycle: build a world, despawn the first 10%, respawn 5%.
--
-- The spawn phase is dominated by per-element overhead rather than by the
-- store, so there are two versions: the per-entity one calls 'insert' in a
-- loop, and the batch one hands the whole id range over at once. Both must
-- leave the world in the same state; main checks the count.
runCycle :: SparseSet Float -> SparseSet Float -> IO Int
runCycle pos vel = do
  mapM_ (\e -> insert pos e 0) [0 .. nEntity - 1]
  mapM_ (\e -> insert vel e 1) [0 .. nEntity `div` 2 - 1]
  mapM_ (\e -> delete pos e >> delete vel e) [0 .. nEntity `div` 10 - 1]
  mapM_ (\e -> insert pos e 0 >> insert vel e 2)
        [nEntity .. nEntity + nEntity `div` 20 - 1]
  forEachJoin vel pos (\(vx) _ -> vx)
  n <- size pos
  pure n

-- The same work, with the bulk spawn/respawn phases done through 'insertMany'.
runCycleBatch :: SparseSet Float -> SparseSet Float -> IO Int
runCycleBatch pos vel = do
  insertMany pos (U.fromList [0 .. nEntity - 1]) (U.replicate nEntity 0)
  insertMany vel (U.fromList [0 .. nEntity `div` 2 - 1])
                (U.replicate (nEntity `div` 2) 1)
  mapM_ (\e -> delete pos e >> delete vel e) [0 .. nEntity `div` 10 - 1]
  insertMany pos (U.fromList [nEntity .. nEntity + nEntity `div` 20 - 1])
                (U.replicate (nEntity `div` 20) 0)
  insertMany vel (U.fromList [nEntity .. nEntity + nEntity `div` 20 - 1])
                (U.replicate (nEntity `div` 20) 2)
  forEachJoin vel pos (\(vx) _ -> vx)
  n <- size pos
  pure n

main :: IO ()
main = do
  pos <- newSparseSet 131072 16384 :: IO (SparseSet Float)
  vel <- newSparseSet 131072 16384 :: IO (SparseSet Float)
  n <- runCycle pos vel
  printf "one cycle leaves %d entities in the position store\n" n
  ts <- replicateM nRuns (timeIt (replicateM reps (runCycle pos vel)))
  let tPer = minimum ts
  printf "  lifecycle: %6.2f ns/entity/cycle  (ck=%d)\n" (tPer :: Double) n

  nB <- runCycleBatch pos vel
  if nB /= n then error ("batch cycle diverged: " ++ show nB) else pure ()
  tsB <- replicateM nRuns (timeIt (replicateM reps (runCycleBatch pos vel)))
  let tBat = minimum tsB
  printf "  lifecycle batch: %6.2f ns/entity/cycle  (%.2fx, ck=%d)\n"
         (tBat :: Double) (tPer / tBat :: Double) nB
  putStrLn "  reference: hecs 0.11  36.60 ns/entity/cycle"
