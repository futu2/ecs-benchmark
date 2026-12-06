{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeApplications #-}
{-# LANGUAGE TypeFamilies #-}

-- | Entity-count scaling for apecs 0.10.1, tuned.
--
-- See @SparseBench.hs@ for the rationale. The cache capacity is a type-level
-- constant, so each entity count gets its own world and its own
-- next-power-of-two cache: 1024 for 1 K, 16384 for 10 K, 131072 for 100 K and
-- 1048576 for 1 M. A single 1 M-slot cache would make the small sizes measure
-- a million-tag scan per query, which is a property of the chosen capacity,
-- not of apecs at that entity count.
--
-- Each world holds @n@ entities of which the first @n / 2@ carry a velocity,
-- so the query visits @n / 2@. An earlier version put both components on all
-- @n@ entities and divided by @n@, which measured a working set twice the size
-- of the Rust and C# columns at the same label.
--
-- The sweep still stops at 1 M: going further would mean allocating
-- hundreds of megabytes to gigabytes of cache in this process, and the
-- interesting apecs result is the flat per-entity cost once the cache fits.
-- The larger Rust and olmecs rows still show the cache transition; apecs
-- reports @n/a@ there rather than a number from a different configuration.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, when)
import System.Environment (getArgs)
import Data.Proxy (Proxy (..))
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import Text.Printf (printf)

newtype P1K = P1K (Float, Float) deriving (Eq, Show)
newtype instance U.Vector P1K = V_P1K (U.Vector (Float, Float))
newtype instance U.MVector s P1K = MV_P1K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector P1K
deriving newtype instance G.Vector U.Vector P1K
instance U.Unbox P1K
instance Component P1K where type Storage P1K = UCache 1024 (Map P1K)

newtype V1K = V1K (Float, Float) deriving (Show)
newtype instance U.Vector V1K = V_V1K (U.Vector (Float, Float))
newtype instance U.MVector s V1K = MV_V1K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V1K
deriving newtype instance G.Vector U.Vector V1K
instance U.Unbox V1K
instance Component V1K where type Storage V1K = UCache 1024 (Map V1K)

newtype P10K = P10K (Float, Float) deriving (Eq, Show)
newtype instance U.Vector P10K = V_P10K (U.Vector (Float, Float))
newtype instance U.MVector s P10K = MV_P10K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector P10K
deriving newtype instance G.Vector U.Vector P10K
instance U.Unbox P10K
instance Component P10K where type Storage P10K = UCache 16384 (Map P10K)

newtype V10K = V10K (Float, Float) deriving (Show)
newtype instance U.Vector V10K = V_V10K (U.Vector (Float, Float))
newtype instance U.MVector s V10K = MV_V10K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V10K
deriving newtype instance G.Vector U.Vector V10K
instance U.Unbox V10K
instance Component V10K where type Storage V10K = UCache 16384 (Map V10K)

newtype P100K = P100K (Float, Float) deriving (Eq, Show)
newtype instance U.Vector P100K = V_P100K (U.Vector (Float, Float))
newtype instance U.MVector s P100K = MV_P100K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector P100K
deriving newtype instance G.Vector U.Vector P100K
instance U.Unbox P100K
instance Component P100K where type Storage P100K = UCache 131072 (Map P100K)

newtype V100K = V100K (Float, Float) deriving (Show)
newtype instance U.Vector V100K = V_V100K (U.Vector (Float, Float))
newtype instance U.MVector s V100K = MV_V100K (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V100K
deriving newtype instance G.Vector U.Vector V100K
instance U.Unbox V100K
instance Component V100K where type Storage V100K = UCache 131072 (Map V100K)

newtype P1M = P1M (Float, Float) deriving (Eq, Show)
newtype instance U.Vector P1M = V_P1M (U.Vector (Float, Float))
newtype instance U.MVector s P1M = MV_P1M (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector P1M
deriving newtype instance G.Vector U.Vector P1M
instance U.Unbox P1M
instance Component P1M where type Storage P1M = UCache 1048576 (Map P1M)

newtype V1M = V1M (Float, Float) deriving (Show)
newtype instance U.Vector V1M = V_V1M (U.Vector (Float, Float))
newtype instance U.MVector s V1M = MV_V1M (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V1M
deriving newtype instance G.Vector U.Vector V1M
instance U.Unbox V1M
instance Component V1M where type Storage V1M = UCache 1048576 (Map V1M)

makeWorld "World1K" [''P1K, ''V1K]
makeWorld "World10K" [''P10K, ''V10K]
makeWorld "World100K" [''P100K, ''V100K]
makeWorld "World1M" [''P1M, ''V1M]

nRuns :: Int
nRuns = 3

-- | Keep the measured work bounded: apecs repeats a whole query, so the
-- repetition count scales down with the entity count.
repsFor :: Int -> Int
repsFor n = max 3 (min 200 (2_000_000 `div` max 1 n))

timeIt :: Int -> Int -> IO () -> IO Double
timeIt n reps act = do
  t0 <- getMonotonicTimeNSec
  let loop !i | i >= reps = pure ()
               | otherwise = act >> loop (i + 1)
  loop 0
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral n

-- | Abstract over the four world types so the timing loop is written once.
class ScaleWorld w where
  initScale :: IO w
  spawnScale :: w -> Int -> IO ()
  stepScale :: w -> IO ()
  checkScale :: w -> IO ()
  checksumScale :: w -> IO Double

instance ScaleWorld World1K where
  initScale = initWorld1K
  spawnScale w n = runSystem (forM_ [0 .. n - 1] $ \i ->
    if i < n `div` 2
      then newEntity_ (P1K (0, 0), V1K (1, 0.5))
      else newEntity_ (P1K (0, 0))) w
  stepScale w = runSystem (cmap (\(V1K (vx, vy), P1K (px, py)) -> P1K (px + vx, py + vy))) w
  checkScale w = do
    p0 <- runSystem (get (Entity 0)) w
    if p0 == P1K (1, 0.5) then pure () else error "scale: warm-up join did nothing"
  checksumScale w = runSystem (cfold (\acc (P1K (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance ScaleWorld World10K where
  initScale = initWorld10K
  spawnScale w n = runSystem (forM_ [0 .. n - 1] $ \i ->
    if i < n `div` 2
      then newEntity_ (P10K (0, 0), V10K (1, 0.5))
      else newEntity_ (P10K (0, 0))) w
  stepScale w = runSystem (cmap (\(V10K (vx, vy), P10K (px, py)) -> P10K (px + vx, py + vy))) w
  checkScale w = do
    p0 <- runSystem (get (Entity 0)) w
    if p0 == P10K (1, 0.5) then pure () else error "scale: warm-up join did nothing"
  checksumScale w = runSystem (cfold (\acc (P10K (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance ScaleWorld World100K where
  initScale = initWorld100K
  spawnScale w n = runSystem (forM_ [0 .. n - 1] $ \i ->
    if i < n `div` 2
      then newEntity_ (P100K (0, 0), V100K (1, 0.5))
      else newEntity_ (P100K (0, 0))) w
  stepScale w = runSystem (cmap (\(V100K (vx, vy), P100K (px, py)) -> P100K (px + vx, py + vy))) w
  checkScale w = do
    p0 <- runSystem (get (Entity 0)) w
    if p0 == P100K (1, 0.5) then pure () else error "scale: warm-up join did nothing"
  checksumScale w = runSystem (cfold (\acc (P100K (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance ScaleWorld World1M where
  initScale = initWorld1M
  spawnScale w n = runSystem (forM_ [0 .. n - 1] $ \i ->
    if i < n `div` 2
      then newEntity_ (P1M (0, 0), V1M (1, 0.5))
      else newEntity_ (P1M (0, 0))) w
  stepScale w = runSystem (cmap (\(V1M (vx, vy), P1M (px, py)) -> P1M (px + vx, py + vy))) w
  checkScale w = do
    p0 <- runSystem (get (Entity 0)) w
    if p0 == P1M (1, 0.5) then pure () else error "scale: warm-up join did nothing"
  checksumScale w = runSystem (cfold (\acc (P1M (x, _)) -> acc + realToFrac x) (0 :: Double)) w

runOne :: forall w. ScaleWorld w => Proxy w -> Int -> IO ()
runOne _ n = do
  let reps = repsFor n
      half = n `div` 2
  t0 <- getMonotonicTimeNSec
  w <- initScale @w
  spawnScale w n
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let act = stepScale w
  act
  checkScale w
  ts <- replicateM nRuns (timeIt half reps act)
  -- read back the whole visited set after timing: a join that visits the wrong
  -- prefix cannot look fast.
  ck <- checksumScale w
  let upd = minimum ts * fromIntegral half
  printf "  %-10d %12.3f %10d  (build=%.0f, update=%.0f, checksum=%.0f)\n"
    n (minimum ts :: Double) reps bld upd (ck :: Double)

main :: IO ()
main = do
  as <- getArgs
  -- Extra args select a subset of sizes; see the olmecs driver.
  let want n = null as || show n `elem` as
  putStrLn "apecs 0.10.1 (UCache stores sized per entity count), position += velocity:"
  putStrLn ""
  printf "  %-10s %12s %10s\n" "entities" "ns/entity" "reps"
  when (want 1000) $ runOne (Proxy @World1K) 1000
  when (want 10000) $ runOne (Proxy @World10K) 10000
  when (want 100000) $ runOne (Proxy @World100K) 100000
  when (want 1000000) $ runOne (Proxy @World1M) 1000000
