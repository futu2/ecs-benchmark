{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @shapes-<width>@ scenario on the game-facing API.
--
-- 10000 entities, of which the first 1000 carry a velocity, so the join visits
-- 1000 of 10000 -- the same world the Rust, C++ and C# drivers build and the
-- same shape as @dense@. An earlier version of this file built 1000 entities
-- with both components on all of them: the visited count was right, but the
-- working set was a tenth of the other columns', so @f32x8@ was measured
-- L1-resident for olmecs and L2-resident for every framework it was compared
-- against. The row is not comparable across that change.
--
-- The checksum is read back after timing, over the whole component set, so a
-- join that silently visits the wrong prefix cannot look fast. It is a
-- fingerprint of (work x repeats): changing @reps@ changes the value.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import Text.Printf (printf)
import System.Environment (getArgs)

import qualified Olmecs as DW

data P2 = P2 !Float !Float deriving (Generic)
data V2 = V2 !Float !Float deriving (Generic)
data P4 = P4 !Float !Float !Float !Float deriving (Generic)
data V4 = V4 !Float !Float !Float !Float deriving (Generic)
data P8 = P8 !Float !Float !Float !Float !Float !Float !Float !Float deriving (Generic)
data V8 = V8 !Float !Float !Float !Float !Float !Float !Float !Float deriving (Generic)

nEntity, hits, reps, nRuns :: Int
nEntity = 10000
hits = 1000
reps = 2000
nRuns = 8

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral hits

run2 :: Double -> String -> DW.World '[P2, V2] -> IO ()
run2 bld label w = do
  let step = DW.runSystem
               (DW.cmap (\(V2 vx vy, P2 px py) -> P2 (px + vx) (py + vy))) w
  step -- warm up before the timed runs
  ts <- replicateM nRuns (timeIt step)
  ck <- DW.runSystem (DW.cfold (\acc (P2 x _) -> acc + realToFrac x) (0 :: Double)) w
  let upd = minimum ts * fromIntegral hits
  printf "  %-8s %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    label (minimum ts :: Double) hits bld upd (ck :: Double)

run4 :: Double -> String -> DW.World '[P4, V4] -> IO ()
run4 bld label w = do
  let step = DW.runSystem
               (DW.cmap (\(V4 a b c d, P4 x y z w') ->
                           P4 (x+a) (y+b) (z+c) (w'+d))) w
  step -- warm up before the timed runs
  ts <- replicateM nRuns (timeIt step)
  ck <- DW.runSystem (DW.cfold (\acc (P4 x _ _ _) -> acc + realToFrac x) (0 :: Double)) w
  let upd = minimum ts * fromIntegral hits
  printf "  %-8s %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    label (minimum ts :: Double) hits bld upd (ck :: Double)

run8 :: Double -> String -> DW.World '[P8, V8] -> IO ()
run8 bld label w = do
  let step = DW.runSystem
               (DW.cmap (\(V8 a b c d e f g h, P8 x y z w' p q r s) ->
                           P8 (x+a) (y+b) (z+c) (w'+d) (p+e) (q+f) (r+g) (s+h))) w
  step -- warm up before the timed runs
  ts <- replicateM nRuns (timeIt step)
  ck <- DW.runSystem (DW.cfold (\acc (P8 x _ _ _ _ _ _ _) -> acc + realToFrac x) (0 :: Double)) w
  let upd = minimum ts * fromIntegral hits
  printf "  %-8s %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    label (minimum ts :: Double) hits bld upd (ck :: Double)

-- | @n@ entities with a position; the first @hits@ also get a velocity. Built
-- through the game API a user writes, one entity at a time: the tuple spawn
-- covers both components in one call where they are both present.
build2 :: IO (DW.World '[P2, V2])
build2 = do
  w <- DW.newWorld @(DW.World '[P2, V2]) (nEntity * 2) nEntity
  DW.runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        if i < hits
          then DW.spawn (P2 0 0, V2 1 0.5)
          else DW.spawn (P2 0 0) )
    w
  pure w

build4 :: IO (DW.World '[P4, V4])
build4 = do
  w <- DW.newWorld @(DW.World '[P4, V4]) (nEntity * 2) nEntity
  DW.runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        if i < hits
          then DW.spawn (P4 0 0 0 0, V4 1 0.5 1 0.5)
          else DW.spawn (P4 0 0 0 0) )
    w
  pure w

build8 :: IO (DW.World '[P8, V8])
build8 = do
  w <- DW.newWorld @(DW.World '[P8, V8]) (nEntity * 2) nEntity
  DW.runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        if i < hits
          then DW.spawn (P8 0 0 0 0 0 0 0 0, V8 1 0.5 1 0.5 1 0.5 1 0.5)
          else DW.spawn (P8 0 0 0 0 0 0 0 0) )
    w
  pure w

main :: IO ()
main = do
  as <- getArgs
  let which = case as of (x:_) -> x; _ -> "all"
      want l = which == "all" || which == l
  putStrLn "olmecs game API, 10000 entities, 1000 with velocity, position += velocity:"
  if want "f32x2" then do
      t0 <- getMonotonicTimeNSec
      w <- build2
      t1 <- getMonotonicTimeNSec
      run2 (fromIntegral (t1 - t0)) "f32x2" w
    else pure ()
  if want "f32x4" then do
      t0 <- getMonotonicTimeNSec
      w <- build4
      t1 <- getMonotonicTimeNSec
      run4 (fromIntegral (t1 - t0)) "f32x4" w
    else pure ()
  if want "f32x8" then do
      t0 <- getMonotonicTimeNSec
      w <- build8
      t1 <- getMonotonicTimeNSec
      run8 (fromIntegral (t1 - t0)) "f32x8" w
    else pure ()
  putStrLn "reference (RESULTS.md, same workload):"
  putStrLn "  hecs 0.11    f32x2 0.483  f32x4 1.028  f32x8 1.276"