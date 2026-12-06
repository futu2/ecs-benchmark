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

-- | The @three-components@ scenario for apecs 0.10.1, tuned.
--
-- Same workload as the olmecs and Rust drivers: 10000 entities, the first 1000
-- carry Velocity and Health, and the query reads all three and writes Position.
-- The three caches are sized to the component counts (Position 10000 -> 16384,
-- the two 1000-entity components -> 1024), the same rule as the other apecs
-- rows. Iterating a cache is linear in its capacity, so an oversized cache
-- would measure tags rather than work.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import Text.Printf (printf)

newtype Position = Position (Float, Float) deriving (Show)
newtype instance U.Vector Position = V_Position (U.Vector (Float, Float))
newtype instance U.MVector s Position = MV_Position (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Position
deriving newtype instance G.Vector U.Vector Position
instance U.Unbox Position

newtype Velocity = Velocity (Float, Float) deriving (Show)
newtype instance U.Vector Velocity = V_Velocity (U.Vector (Float, Float))
newtype instance U.MVector s Velocity = MV_Velocity (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Velocity
deriving newtype instance G.Vector U.Vector Velocity
instance U.Unbox Velocity

newtype Health = Health Float deriving (Show)
newtype instance U.Vector Health = V_Health (U.Vector Float)
newtype instance U.MVector s Health = MV_Health (U.MVector s Float)
deriving newtype instance GM.MVector U.MVector Health
deriving newtype instance G.Vector U.Vector Health
instance U.Unbox Health

instance Component Position where type Storage Position = UCache 16384 (Map Position)
instance Component Velocity where type Storage Velocity = UCache 1024 (Map Velocity)
instance Component Health where type Storage Health = UCache 1024 (Map Health)

makeWorld "World" [''Position, ''Velocity, ''Health]

worldSize, hits, reps, nRuns :: Int
worldSize = 10000
hits = worldSize `div` 10
reps = 200
nRuns = 5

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
  w <- initWorld
  runSystem
    ( forM_ [0 .. worldSize - 1] $ \i ->
        if i < hits
          then newEntity_ (Position (0, 0), Velocity (1, 0.5), Health 1.0)
          else newEntity_ (Position (0, 0))
    )
    w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = runSystem
        (cmap (\(Velocity (vx, vy), Position (px, py), Health h) ->
                 Position (px + vx, py + vy + h * 0.5)))
        w
  step
  ck <- runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt hits step)
  let upd = minimum ts * fromIntegral hits
  printf "  three-components %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) hits bld upd ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): three-components 0.764"
