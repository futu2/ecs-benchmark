{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @spawn@ scenario: build 10000 entities with @Position@ and @Velocity@
-- through the game-facing API, one entity at a time.
--
-- This is the control for @bulk-spawn@: the same world, built through the
-- per-entity constructor. olmecs has no batch spawn API above 'spawn' (the
-- lower-level 'insertMany' is a store operation the user does not write
-- against), so its bulk row is n/a rather than a different operation.
module Main (main) where

import Control.Monad (forM_, replicateM)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Generic)
data Velocity = Velocity !Float !Float deriving (Generic)

type World = DW.World '[Position, Velocity]

nEntity, nRuns :: Int
nEntity = 10000
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- getMonotonicTimeNSec
  act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)

-- | @n@ entities, each with a position and a velocity, through the game API a
-- user writes: one tuple spawn covers both components in one call. An earlier
-- version spawned the position and inserted the velocity separately, inside a
-- per-entity 'runSystem' -- two constructor paths per entity where every other
-- column calls one. That measured the overhead of the split, not the cost of
-- the constructor, so the row was not comparable.
build :: IO World
build = do
  w <- DW.newWorld @World (nEntity * 2) nEntity
  DW.runSystem
    ( forM_ [0 .. nEntity - 1] $ \i ->
        DW.spawn (Position 0 0, Velocity (1 + fromIntegral i) 0.5) )
    w
  pure w

-- | The same world through the batch constructor: every component is inserted
-- once for the whole batch. The input list is built here, like the other
-- frameworks' batch drivers build their source values.
buildBulk :: IO World
buildBulk = do
  w <- DW.newWorld @World (nEntity * 2) nEntity
  _ <- DW.runSystem
         (DW.spawnMany
            [ (Position (fromIntegral i) 0, Velocity (1 + fromIntegral i) 0.5)
            | i <- [0 .. nEntity - 1] ])
         w
  pure w

main :: IO ()
main = do
  w <- build
  ck <- DW.runSystem (DW.cfold (\acc (Position _ _) -> acc + (1 :: Int)) 0) w
  ts <- replicateM nRuns (timeIt (build >> pure ()))
  let upd = minimum ts
  printf "  spawn %6.3f ns/entity  (hits=%d, build=%d, update=%.0f, checksum=%d)\n"
    (minimum ts / fromIntegral nEntity :: Double) nEntity (0 :: Int) upd ck
  wb <- buildBulk
  ckb <- DW.runSystem (DW.cfold (\acc (Position x _) -> acc + realToFrac x) (0 :: Double)) wb
  tsb <- replicateM nRuns (timeIt (buildBulk >> pure ()))
  let updb = minimum tsb
  printf "  bulk-spawn %6.3f ns/entity  (hits=%d, build=%d, update=%.0f, checksum=%.0f)\n"
    (minimum tsb / fromIntegral nEntity :: Double) nEntity (0 :: Int) updb ckb