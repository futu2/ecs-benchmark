{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @shapes-<width>@ scenario on the game-facing API.
--
-- It used to call 'Dynamecs.SimdLanes.joinSimdN' on a raw 'ArchN' — a kernel
-- that emits @addps@ directly. That is a real engine in this package, but it is
-- not what 'Dynamecs' (the game API) exposes, so its 0.127–0.687 ns/visited was
-- being reported next to hecs as if a user could write it. They cannot: the
-- standard world stores components as typed values and `mapC` takes a function
-- over those values, so the loop is scalar. This file measures that loop.
--
-- Same workload as before: 1000 entities, each with a position and a velocity,
-- @position += velocity@. The only variable is the component width (2, 4, 8
-- floats), so the three rows still answer the question the scenario asks.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics (Generic)
import Text.Printf (printf)
import System.Environment (getArgs)

import qualified Dynamecs as DW

data P2 = P2 !Float !Float deriving (Generic)
data V2 = V2 !Float !Float deriving (Generic)
data P4 = P4 !Float !Float !Float !Float deriving (Generic)
data V4 = V4 !Float !Float !Float !Float deriving (Generic)
data P8 = P8 !Float !Float !Float !Float !Float !Float !Float !Float deriving (Generic)
data V8 = V8 !Float !Float !Float !Float !Float !Float !Float !Float deriving (Generic)

nEntity, reps, nRuns :: Int
nEntity = 1000
reps = 2000
nRuns = 8

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

run2 :: String -> DW.World '[P2, V2] -> IO ()
run2 label w = do
  let step = DW.runSystem
               (DW.mapC (\(V2 vx vy, P2 px py) -> P2 (px + vx) (py + vy))) w
  step
  -- read one back before timing, so a broken join cannot look fast
  P2 x _ <- DW.runSystem (DW.getC (DW.Entity 0)) w
  printf "  %-8s after 1 join: [0,0]=%.0f\n" label x
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run4 :: String -> DW.World '[P4, V4] -> IO ()
run4 label w = do
  let step = DW.runSystem
               (DW.mapC (\(V4 a b c d, P4 x y z w') ->
                           P4 (x+a) (y+b) (z+c) (w'+d))) w
  step
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run8 :: String -> DW.World '[P8, V8] -> IO ()
run8 label w = do
  let step = DW.runSystem
               (DW.mapC (\(V8 a b c d e f g h, P8 x y z w' p q r s) ->
                           P8 (x+a) (y+b) (z+c) (w'+d) (p+e) (q+f) (r+g) (s+h))) w
  step
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

build2 :: IO (DW.World '[P2, V2])
build2 = do
  w <- DW.newWorld @(DW.World '[P2, V2]) (nEntity * 2) nEntity
  forM_ [0 .. nEntity - 1] $ \_ ->
    DW.runSystem (DW.spawn (P2 0 0, V2 1 0.5)) w
  pure w

build4 :: IO (DW.World '[P4, V4])
build4 = do
  w <- DW.newWorld @(DW.World '[P4, V4]) (nEntity * 2) nEntity
  forM_ [0 .. nEntity - 1] $ \_ ->
    DW.runSystem (DW.spawn (P4 0 0 0 0, V4 1 0.5 1 0.5)) w
  pure w

build8 :: IO (DW.World '[P8, V8])
build8 = do
  w <- DW.newWorld @(DW.World '[P8, V8]) (nEntity * 2) nEntity
  forM_ [0 .. nEntity - 1] $ \_ ->
    DW.runSystem (DW.spawn (P8 0 0 0 0 0 0 0 0, V8 1 0.5 1 0.5 1 0.5 1 0.5)) w
  pure w

main :: IO ()
main = do
  as <- getArgs
  let which = case as of (x:_) -> x; _ -> "all"
      want l = which == "all" || which == l
  putStrLn "dynamecs game API, 1000 entities, position += velocity:"
  if want "f32x2" then build2 >>= run2 "f32x2" else pure ()
  if want "f32x4" then build4 >>= run4 "f32x4" else pure ()
  if want "f32x8" then build8 >>= run8 "f32x8" else pure ()
  putStrLn "reference (RESULTS.md, same workload):"
  putStrLn "  hecs 0.11    f32x2 0.481  f32x4 1.015  f32x8 1.265"
