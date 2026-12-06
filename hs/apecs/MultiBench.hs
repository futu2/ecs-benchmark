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

-- | The @multi-query@ scenario for apecs 0.10.1, tuned.
--
-- Four two-float components in four caches of 16384 (10000 entities), four
-- c/+= queries per frame. Same workload as every other driver.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import Text.Printf (printf)

newtype Qa = Qa (Float, Float) deriving (Show)
newtype instance U.Vector Qa = V_Qa (U.Vector (Float, Float))
newtype instance U.MVector s Qa = MV_Qa (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Qa
deriving newtype instance G.Vector U.Vector Qa
instance U.Unbox Qa

newtype Qb = Qb (Float, Float) deriving (Show)
newtype instance U.Vector Qb = V_Qb (U.Vector (Float, Float))
newtype instance U.MVector s Qb = MV_Qb (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Qb
deriving newtype instance G.Vector U.Vector Qb
instance U.Unbox Qb

newtype Qc = Qc (Float, Float) deriving (Show)
newtype instance U.Vector Qc = V_Qc (U.Vector (Float, Float))
newtype instance U.MVector s Qc = MV_Qc (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Qc
deriving newtype instance G.Vector U.Vector Qc
instance U.Unbox Qc

newtype Qd = Qd (Float, Float) deriving (Show)
newtype instance U.Vector Qd = V_Qd (U.Vector (Float, Float))
newtype instance U.MVector s Qd = MV_Qd (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Qd
deriving newtype instance G.Vector U.Vector Qd
instance U.Unbox Qd

instance Component Qa where type Storage Qa = UCache 16384 (Map Qa)
instance Component Qb where type Storage Qb = UCache 16384 (Map Qb)
instance Component Qc where type Storage Qc = UCache 16384 (Map Qc)
instance Component Qd where type Storage Qd = UCache 16384 (Map Qd)

makeWorld "World" [''Qa, ''Qb, ''Qc, ''Qd]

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

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- initWorld
  runSystem
    ( forM_ [0 .. worldSize - 1] $ \_ ->
        newEntity_ (Qa (0, 0), Qb (1, 0.5), Qc (2, 0.25), Qd (3, 0.125))
    )
    w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = runSystem
        ( do
            cmap (\(Qb (bx, by), Qa _) -> Qa (bx + 1, by + 0.5))
            cmap (\(Qc (cx, cy), Qb _) -> Qb (cx + 1, cy + 0.5))
            cmap (\(Qd (dx, dy), Qc _) -> Qc (dx + 1, dy + 0.5))
            cmap (\(Qa (ax, ay), Qd _) -> Qd (ax + 1, ay + 0.5))
        )
        w
  step
  ck <- runSystem
          ( do
              a <- cfold (\acc (Qa (x, _)) -> acc + realToFrac x) (0 :: Double)
              b <- cfold (\acc (Qb (x, _)) -> acc + realToFrac x) a
              c <- cfold (\acc (Qc (x, _)) -> acc + realToFrac x) b
              cfold (\acc (Qd (x, _)) -> acc + realToFrac x) c
          )
          w
  ts <- replicateM nRuns (timeIt (4 * worldSize) step)
  let upd = minimum ts * fromIntegral (4 * worldSize)
  printf "  multi-query %6.3f ns/visited  (visits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) (4 * worldSize) bld upd ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): multi-query 0.541"
