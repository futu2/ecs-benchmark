{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | Multithreaded bulk iteration for olmecs, supplementary to the single-core
-- table and written to @results/parallel.txt@.
--
-- The workload is the same fused @pos += vel@ loop over @n@ entities; serial
-- and @cmapParWith@ are measured in the same process on the same world, so the
-- speedup is intra-process, not against a number from another window.
--
-- Usage:
--
-- > ParallelBench <entities> +RTS -N<capabilities>
--
-- Output, one line:
--
-- > olmecs|threads|entities|serial_ns|parallel_ns|speedup|checksum
module Main (main) where

import Control.Monad (forM_, replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Conc (getNumCapabilities)
import GHC.Generics (Generic)
import System.Environment (getArgs)
import Text.Printf (printf)

import qualified Olmecs as O

data Position = Position !Float !Float deriving (Show, Generic)
data Velocity = Velocity !Float !Float deriving (Show, Generic)

type World = O.World '[Position, Velocity]

nRuns :: Int
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0) * 1e9

build :: Int -> IO World
build n = do
  w <- O.newWorld @World (n + 1) (n + 1)
  forM_ [0 .. n - 1] $ \_ ->
    O.runSystem (O.spawn (Position 0 0, Velocity 1 0.5)) w
  pure w

step :: O.System World ()
step = O.cmap (\(Velocity vx vy, Position px py) -> Position (px + vx) (py + vy))

stepPar :: Int -> O.System World ()
stepPar k = O.cmapParWith k (\(Velocity vx vy, Position px py) -> Position (px + vx) (py + vy))

measure :: O.System World () -> World -> IO Double
measure sys w = do
  let act = O.runSystem sys w
  act -- warm up
  minimum <$> replicateM nRuns (timeIt act)

main :: IO ()
main = do
  as <- getArgs
  let n = case as of (x : _) -> read x; _ -> 1_000_000
  caps <- getNumCapabilities
  w <- build n
  tSerial <- measure step w
  tPar <- measure (stepPar caps) w
  ck <- O.runSystem (O.cfold (\acc (Position x _) -> acc + realToFrac x) (0 :: Double)) w
  printf "olmecs|%d|%d|%.1f|%.1f|%.2f|%.1f\n"
    caps n tSerial tPar (tSerial / tPar) ck