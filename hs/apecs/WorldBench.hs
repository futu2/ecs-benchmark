{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @many-archetypes@ scenario for apecs 0.10.1, on the default 'Map'
-- store. See @SparseBench.hs@ for why the uncached store is the one measured.
--
-- apecs has no archetypes: every component store is independent, so 8000
-- entities over eight component sets is eight independent @Map@ inserts. The
-- query mutates @Position@, which every entity has, so this row is apecs'
-- single-component sweep — the same logical workload hecs runs over eight
-- archetypes.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)

newtype Position = Position (Float, Float) deriving (Show)
instance Component Position where type Storage Position = Map Position

newtype Velocity = Velocity (Float, Float) deriving (Show)
instance Component Velocity where type Storage Velocity = Map Velocity

newtype Tag = Tag Int deriving (Show)
instance Component Tag where type Storage Tag = Map Tag

newtype Exact = Exact Bool deriving (Show)
instance Component Exact where type Storage Exact = Map Exact

makeWorld "World" [''Position, ''Velocity, ''Tag, ''Exact]

nEntity, nArch, reps, nRuns :: Int
nEntity = 8000
nArch = 8
reps = 50
nRuns = 5

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral visited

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
  w <- build
  let step = runSystem (cmap (\(Position (x, y)) -> Position (x + 1, y))) w
  step
  ck <- runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt nEntity step)
  printf "  cmap one component  %6.3f ns/visited\n" (minimum ts :: Double)
  printf "  checksum: pos[0] = %.1f\n" ck
