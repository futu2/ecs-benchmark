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

-- | The @spawn@ scenario for apecs 0.10.1, tuned.
--
-- 10000 entities with @Position@ and @Velocity@, built one at a time with
-- 'newEntity_'. apecs has no batch spawn API: a world is a set of independent
-- component stores, and an entity is created by writing its components. The
-- bulk row is therefore n/a, not a different workload.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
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
instance Component Position where type Storage Position = UCache 16384 (Map Position)

newtype Velocity = Velocity (Float, Float) deriving (Show)
newtype instance U.Vector Velocity = V_Velocity (U.Vector (Float, Float))
newtype instance U.MVector s Velocity = MV_Velocity (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Velocity
deriving newtype instance G.Vector U.Vector Velocity
instance U.Unbox Velocity
instance Component Velocity where type Storage Velocity = UCache 16384 (Map Velocity)

makeWorld "World" [''Position, ''Velocity]

nEntity, nRuns :: Int
nEntity = 10000
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0) * 1e9

build :: IO World
build = do
  w <- initWorld
  runSystem
    ( forM_ [0 .. nEntity - 1] $ \(_ :: Int) ->
        newEntity_ (Position (0, 0), Velocity (1, 0.5))
    )
    w
  pure w

main :: IO ()
main = do
  w <- build
  ck <- runSystem (cfold (\acc (Position _) -> acc + (1 :: Int)) 0) w
  ts <- replicateM nRuns (timeIt (build >> pure ()))
  printf "  spawn %6.3f ns/entity  (hits=%d, checksum=%d)\n"
    (minimum ts / fromIntegral nEntity :: Double) nEntity ck
  putStrLn "  bulk-spawn n/a (no batch spawn API above newEntity_)"