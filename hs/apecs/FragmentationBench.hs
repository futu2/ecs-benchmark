{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @fragmentation@ scenario for apecs 0.10.1, tuned.
--
-- 5000 entities spread over 100 component-set combinations of @Position@,
-- @Velocity@ and seven tag components. apecs has no archetypes: every component
-- store is independent, so the 100 combinations are simply 100 different
-- populations across nine stores. All components fit in an 8192-slot 'UCache'
-- (the next power of two above 5000), so the query never spills.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_, when)
import GHC.Clock (getMonotonicTimeNSec)
import Data.Bits (testBit)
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
instance Component Position where type Storage Position = UCache 8192 (Map Position)

newtype Velocity = Velocity (Float, Float) deriving (Show)
newtype instance U.Vector Velocity = V_Velocity (U.Vector (Float, Float))
newtype instance U.MVector s Velocity = MV_Velocity (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Velocity
deriving newtype instance G.Vector U.Vector Velocity
instance U.Unbox Velocity
instance Component Velocity where type Storage Velocity = UCache 8192 (Map Velocity)

newtype T0 = T0 Int deriving (Show)
newtype instance U.Vector T0 = V_T0 (U.Vector Int)
newtype instance U.MVector s T0 = MV_T0 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T0
deriving newtype instance G.Vector U.Vector T0
instance U.Unbox T0
instance Component T0 where type Storage T0 = UCache 8192 (Map T0)

newtype T1 = T1 Int deriving (Show)
newtype instance U.Vector T1 = V_T1 (U.Vector Int)
newtype instance U.MVector s T1 = MV_T1 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T1
deriving newtype instance G.Vector U.Vector T1
instance U.Unbox T1
instance Component T1 where type Storage T1 = UCache 8192 (Map T1)

newtype T2 = T2 Int deriving (Show)
newtype instance U.Vector T2 = V_T2 (U.Vector Int)
newtype instance U.MVector s T2 = MV_T2 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T2
deriving newtype instance G.Vector U.Vector T2
instance U.Unbox T2
instance Component T2 where type Storage T2 = UCache 8192 (Map T2)

newtype T3 = T3 Int deriving (Show)
newtype instance U.Vector T3 = V_T3 (U.Vector Int)
newtype instance U.MVector s T3 = MV_T3 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T3
deriving newtype instance G.Vector U.Vector T3
instance U.Unbox T3
instance Component T3 where type Storage T3 = UCache 8192 (Map T3)

newtype T4 = T4 Int deriving (Show)
newtype instance U.Vector T4 = V_T4 (U.Vector Int)
newtype instance U.MVector s T4 = MV_T4 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T4
deriving newtype instance G.Vector U.Vector T4
instance U.Unbox T4
instance Component T4 where type Storage T4 = UCache 8192 (Map T4)

newtype T5 = T5 Int deriving (Show)
newtype instance U.Vector T5 = V_T5 (U.Vector Int)
newtype instance U.MVector s T5 = MV_T5 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T5
deriving newtype instance G.Vector U.Vector T5
instance U.Unbox T5
instance Component T5 where type Storage T5 = UCache 8192 (Map T5)

newtype T6 = T6 Int deriving (Show)
newtype instance U.Vector T6 = V_T6 (U.Vector Int)
newtype instance U.MVector s T6 = MV_T6 (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector T6
deriving newtype instance G.Vector U.Vector T6
instance U.Unbox T6
instance Component T6 where type Storage T6 = UCache 8192 (Map T6)

makeWorld "World" [''Position, ''Velocity, ''T0, ''T1, ''T2, ''T3, ''T4, ''T5, ''T6]

nEntity, nArch, reps, nRuns :: Int
nEntity = 5000
nArch = 100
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
    ( forM_ [0 .. nEntity - 1] $ \i -> do
        let a = i `mod` nArch
        e <- newEntity (Position (0, 0), Velocity (1, 0.5))
        when (testBit a 0) $ set e (T0 1)
        when (testBit a 1) $ set e (T1 1)
        when (testBit a 2) $ set e (T2 1)
        when (testBit a 3) $ set e (T3 1)
        when (testBit a 4) $ set e (T4 1)
        when (testBit a 5) $ set e (T5 1)
        when (testBit a 6) $ set e (T6 1)
    )
    w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = runSystem
        (cmap (\(Position (x, y), Velocity (vx, vy)) ->
                 Position (x + vx, y + vy)))
        w
  step
  ck <- runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt nEntity step)
  let upd = minimum ts * fromIntegral nEntity
  printf "  fragmentation %6.3f ns/entity  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) nEntity bld upd ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): fragmentation 1.060"