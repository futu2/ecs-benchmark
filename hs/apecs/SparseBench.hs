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

-- | The @sparse-<pct>@ scenario for apecs 0.10.1, tuned.
--
-- apecs is the closest Haskell relative of olmecs: type-driven components, a
-- @System@ monad over an explicit world, and the same sparse/dense workload
-- this benchmark was built for.
--
-- __Tuned, not raw.__ This column used to run every row on the default 'Map'
-- store, which is a strict @IntMap@ and pays an O(log n) lookup per component
-- access. That made apecs 120–330 ns/visited against 0.5–1 ns for the fast
-- frameworks: a statement about the untuned default, not about what apecs can
-- do. This version uses apecs' own 'UCache' wrapper, which puts the component
-- values in an unboxed vector indexed by @entity .&. mask@. The cache
-- capacity is a type-level constant, so each hit-rate row gets a world whose
-- Velocity cache is the next power of two above that row's component count
-- (128 / 1024 / 8192 / 16384). Position is always present in 10000 entities,
-- so its cache is 16384.
--
-- The capacities are part of the scenario, not a hidden advantage: a game
-- using a cache store has to choose a capacity, and choosing one that matches
-- its component count is the documented way to use it. Iterating a cache is
-- linear in its capacity, so an oversized cache would measure the tags rather
-- than the query. The component values, entity ids and number of visited
-- entities are identical to every other implementation.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import Data.Proxy (Proxy (..))
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import System.Environment (getArgs)
import Text.Printf (printf)

-- | Present on all 10000 entities, cached for the whole world.
newtype Position = Position (Float, Float) deriving (Show)
newtype instance U.Vector Position = V_Position (U.Vector (Float, Float))
newtype instance U.MVector s Position = MV_Position (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Position
deriving newtype instance G.Vector U.Vector Position
instance U.Unbox Position
instance Component Position where
  type Storage Position = UCache 16384 (Map Position)

-- | One Velocity component type per hit rate, because the cache capacity is a
-- type-level constant. Same representation, four capacities.
newtype V1 = V1 (Float, Float) deriving (Show)
newtype instance U.Vector V1 = V_V1 (U.Vector (Float, Float))
newtype instance U.MVector s V1 = MV_V1 (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V1
deriving newtype instance G.Vector U.Vector V1
instance U.Unbox V1
instance Component V1 where type Storage V1 = UCache 128 (Map V1)

newtype V10 = V10 (Float, Float) deriving (Show)
newtype instance U.Vector V10 = V_V10 (U.Vector (Float, Float))
newtype instance U.MVector s V10 = MV_V10 (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V10
deriving newtype instance G.Vector U.Vector V10
instance U.Unbox V10
instance Component V10 where type Storage V10 = UCache 1024 (Map V10)

newtype V50 = V50 (Float, Float) deriving (Show)
newtype instance U.Vector V50 = V_V50 (U.Vector (Float, Float))
newtype instance U.MVector s V50 = MV_V50 (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector V50
deriving newtype instance G.Vector U.Vector V50
instance U.Unbox V50
instance Component V50 where type Storage V50 = UCache 8192 (Map V50)

newtype VHi = VHi (Float, Float) deriving (Show)
newtype instance U.Vector VHi = V_VHi (U.Vector (Float, Float))
newtype instance U.MVector s VHi = MV_VHi (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector VHi
deriving newtype instance G.Vector U.Vector VHi
instance U.Unbox VHi
instance Component VHi where type Storage VHi = UCache 16384 (Map VHi)

makeWorld "World1" [''Position, ''V1]
makeWorld "World10" [''Position, ''V10]
makeWorld "World50" [''Position, ''V50]
makeWorld "WorldHi" [''Position, ''VHi]

worldSize, reps, nRuns :: Int
worldSize = 10000
reps = 200
nRuns = 5

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral visited

-- | Abstract over the four world types so the runner is written once.
class SparseWorld w where
  initSparse :: Int -> IO w
  stepSparse :: w -> IO ()
  checksumSparse :: w -> IO Double

instance SparseWorld World1 where
  initSparse hits = do
    w <- initWorld1
    runSystem
      ( forM_ [0 .. worldSize - 1] $ \i ->
          if i < hits
            then newEntity_ (Position (0, 0), V1 (1, 0.5))
            else newEntity_ (Position (0, 0))
      )
      w
    pure w
  stepSparse w = runSystem (cmap (\(V1 (vx, vy), Position (px, py)) -> Position (px + vx, py + vy))) w
  checksumSparse w = runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance SparseWorld World10 where
  initSparse hits = do
    w <- initWorld10
    runSystem
      ( forM_ [0 .. worldSize - 1] $ \i ->
          if i < hits
            then newEntity_ (Position (0, 0), V10 (1, 0.5))
            else newEntity_ (Position (0, 0))
      )
      w
    pure w
  stepSparse w = runSystem (cmap (\(V10 (vx, vy), Position (px, py)) -> Position (px + vx, py + vy))) w
  checksumSparse w = runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance SparseWorld World50 where
  initSparse hits = do
    w <- initWorld50
    runSystem
      ( forM_ [0 .. worldSize - 1] $ \i ->
          if i < hits
            then newEntity_ (Position (0, 0), V50 (1, 0.5))
            else newEntity_ (Position (0, 0))
      )
      w
    pure w
  stepSparse w = runSystem (cmap (\(V50 (vx, vy), Position (px, py)) -> Position (px + vx, py + vy))) w
  checksumSparse w = runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w

instance SparseWorld WorldHi where
  initSparse hits = do
    w <- initWorldHi
    runSystem
      ( forM_ [0 .. worldSize - 1] $ \i ->
          if i < hits
            then newEntity_ (Position (0, 0), VHi (1, 0.5))
            else newEntity_ (Position (0, 0))
      )
      w
    pure w
  stepSparse w = runSystem (cmap (\(VHi (vx, vy), Position (px, py)) -> Position (px + vx, py + vy))) w
  checksumSparse w = runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w

runPct :: forall w. SparseWorld w => Proxy w -> Int -> IO ()
runPct _ pct = do
  let hits = worldSize * pct `div` 100
  t0 <- getMonotonicTimeNSec
  w <- initSparse @w hits
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = stepSparse w
  step
  ck <- checksumSparse w
  ts <- replicateM nRuns (timeIt hits step)
  let upd = minimum ts * fromIntegral hits
  printf "  sparse-%-4d %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    pct (minimum ts :: Double) hits bld upd ck

main :: IO ()
main = do
  as <- getArgs
  let pcts = case as of
        [] -> [1, 10, 50, 90, 100]
        xs -> map read xs
  putStrLn "apecs 0.10.1 (UCache stores, sized per hit rate), 10000 entities, pos+vel query:"
  forM_ pcts $ \pct -> case pct of
    1 -> runPct (Proxy @World1) pct
    10 -> runPct (Proxy @World10) pct
    50 -> runPct (Proxy @World50) pct
    90 -> runPct (Proxy @WorldHi) pct
    100 -> runPct (Proxy @WorldHi) pct
    _ -> error ("unsupported sparse percentage: " ++ show pct)
