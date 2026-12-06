{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @many-archetypes@ scenario for apecs 0.10.1, tuned.
--
-- See @SparseBench.hs@ for the rationale. apecs has no archetypes: every
-- component store is independent, so 8000 entities over eight component sets
-- is eight independent store populations. All four components fit in an
-- 8192-slot 'UCache' (the next power of two above 8000), and the query mutates
-- @Position@, which every entity has. That makes this row apecs' single-
-- component sweep — the same logical workload hecs runs over eight archetypes.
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
instance Component Position where type Storage Position = UCache 8192 (Map Position)

newtype Velocity = Velocity (Float, Float) deriving (Show)
newtype instance U.Vector Velocity = V_Velocity (U.Vector (Float, Float))
newtype instance U.MVector s Velocity = MV_Velocity (U.MVector s (Float, Float))
deriving newtype instance GM.MVector U.MVector Velocity
deriving newtype instance G.Vector U.Vector Velocity
instance U.Unbox Velocity
instance Component Velocity where type Storage Velocity = UCache 8192 (Map Velocity)

newtype Tag = Tag Int deriving (Show)
newtype instance U.Vector Tag = V_Tag (U.Vector Int)
newtype instance U.MVector s Tag = MV_Tag (U.MVector s Int)
deriving newtype instance GM.MVector U.MVector Tag
deriving newtype instance G.Vector U.Vector Tag
instance U.Unbox Tag
instance Component Tag where type Storage Tag = UCache 8192 (Map Tag)

newtype Exact = Exact Bool deriving (Show)
newtype instance U.Vector Exact = V_Exact (U.Vector Bool)
newtype instance U.MVector s Exact = MV_Exact (U.MVector s Bool)
deriving newtype instance GM.MVector U.MVector Exact
deriving newtype instance G.Vector U.Vector Exact
instance U.Unbox Exact
instance Component Exact where type Storage Exact = UCache 8192 (Map Exact)

makeWorld "World" [''Position, ''Velocity, ''Tag, ''Exact]

nEntity, nArch, reps, nRuns :: Int
nEntity = 8000
nArch = 8
reps = 50
nRuns = 5

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral visited

build :: IO World
build = do
  w <- initWorld
  runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        case i `mod` nArch of
          0 -> newEntity_ (Position (0, 0))
          1 -> newEntity_ (Position (0, 0), Velocity (1, 0.5))
          2 -> newEntity_ (Position (0, 0), Tag 1)
          3 -> newEntity_ (Position (0, 0), Velocity (1, 0.5), Tag 1)
          4 -> newEntity_ (Position (0, 0), Exact True)
          5 -> newEntity_ (Position (0, 0), Velocity (1, 0.5), Exact True)
          6 -> newEntity_ (Position (0, 0), Tag 1, Exact True)
          _ -> newEntity_ (Position (0, 0), Velocity (1, 0.5), Tag 1, Exact True)
    )
    w
  pure w

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- build
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = runSystem (cmap (\(Position (x, y)) -> Position (x + 1, y))) w
  step
  ck <- runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt nEntity step)
  let upd = minimum ts * fromIntegral nEntity
  printf "  cmap one component  %6.3f ns/visited  (hits=%d, build=%.0f, update=%.0f)\n"
    (minimum ts :: Double) nEntity bld upd
  printf "  checksum: pos[0] = %.1f\n" ck
