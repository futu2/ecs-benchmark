{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | Entity-count scaling on the game-facing API.
--
-- @n@ entities, of which the first @n / 2@ carry a velocity; the query visits
-- @n / 2@. An earlier version put both components on all @n@ entities and
-- divided by @n@, so every size measured a working set twice the size of the
-- Rust, C# and C++ columns at the same label. The curve was flat either way,
-- but it was not the same experiment; @SCENARIOS.md@ now states the convention.
module Main (main) where

import Control.Monad (replicateM)
import System.Environment (getArgs)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Eq, Generic)
data Velocity = Velocity !Float !Float deriving (Generic)

type World = DW.World '[Position, Velocity]

nRuns :: Int
nRuns = 5

repsFor :: Int -> Int
repsFor n = max 20 (min 2000 (200_000_000 `div` max 1 n))

-- | @n@ is the number of entities visited, not the number in the world.
timeIt :: Int -> Int -> IO () -> IO Double
timeIt visited reps act = do
  t0 <- getMonotonicTimeNSec
  let loop !i | i >= reps = pure ()
               | otherwise = act >> loop (i + 1)
  loop 0
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral visited

runOne :: Int -> IO Double
runOne n = do
  let half = n `div` 2
      reps = repsFor n
  t0 <- getMonotonicTimeNSec
  w <- DW.newWorld @World n n
  let go !i
        | i >= n = pure ()
        | otherwise = do
            if i < half
              then DW.spawn (Position 0 0, Velocity 1 0.5)
              else DW.spawn (Position 0 0)
            go (i + 1)
  DW.runSystem (go 0) w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let act = DW.runSystem
              (DW.cmap (\(Velocity vx vy, Position px py) ->
                          Position (px + vx) (py + vy))) w
  -- warm up, and verify the join actually ran on the visited prefix
  act
  p0 <- DW.runSystem (DW.getC (DW.Entity 0)) w
  if p0 == Position 1 0.5 then pure () else error "scale: warm-up join did nothing"
  ts <- replicateM nRuns (timeIt half reps act)
  -- read back the whole visited set after timing: a broken join cannot look fast
  ck <- DW.runSystem
          (DW.cfold (\acc (Position x _) -> acc + realToFrac x) (0 :: Double)) w
  let upd = minimum ts * fromIntegral half
  printf "  %-10d %12.3f %10d  (build=%.0f, update=%.0f, checksum=%.0f)\n"
    n (minimum ts :: Double) reps bld upd (ck :: Double)
  pure (minimum ts)

main :: IO ()
main = do
  as <- getArgs
  -- Extra args select a subset of sizes, one process per size, so the memory
  -- harness can attribute peak RSS to a single world. A bare run does the sweep.
  let allSizes = [1000, 10_000, 100_000, 1_000_000, 4_000_000, 16_000_000, 32_000_000, 64_000_000]
      sizes = case as of
        [] -> allSizes
        _ -> filter (\n -> show n `elem` as) allSizes
  putStrLn "olmecs game API, position += velocity, per-entity cost across sizes:"
  putStrLn ""
  printf "  %-10s %12s %10s\n" "entities" "ns/entity" "reps"
  mapM_ runOne sizes
  putStrLn ""
  putStrLn "  A rising line at the largest sizes means the working set has left"
  putStrLn "  the cache and the benchmark is measuring memory, not the engine."