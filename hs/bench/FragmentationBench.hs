{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @fragmentation@ scenario: 5000 entities spread over 100 archetypes of
-- 50 entities each. Each archetype carries @Position@ and @Velocity@ plus a
-- distinct subset of seven tag components; the query mutates @Position@ with
-- @Velocity@ in every archetype.
--
-- This separates "many archetypes" from "many entities per archetype":
-- @many-archetypes@ is 8 x 1000, which punishes a bad query planner;
-- 100 x 50 also punishes a bad cache layout. olmecs' sparse set has one store
-- per component, so archetype count cannot change the query path — the row
-- should be flat against @many-archetypes@, and it is.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_, when)
import GHC.Clock (getMonotonicTimeNSec)
import Data.Bits (testBit)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Generic)
data Velocity = Velocity !Float !Float deriving (Generic)
newtype T0 = T0 Int deriving (Generic)
newtype T1 = T1 Int deriving (Generic)
newtype T2 = T2 Int deriving (Generic)
newtype T3 = T3 Int deriving (Generic)
newtype T4 = T4 Int deriving (Generic)
newtype T5 = T5 Int deriving (Generic)
newtype T6 = T6 Int deriving (Generic)

type World = DW.World '[Position, Velocity, T0, T1, T2, T3, T4, T5, T6]

nEntity, nArch, reps, nRuns :: Int
nEntity = 5000
nArch = 100
reps = 2000
nRuns = 8

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral visited

build :: IO World
build = do
  w <- DW.newWorld @World (nEntity * 2) nEntity
  forM_ [0 .. nEntity - 1] $ \i -> do
    let a = i `mod` nArch
    e <- DW.runSystem (DW.spawn (Position 0 0)) w
    DW.runSystem (DW.insertC e (Velocity 1 0.5)) w
    when (testBit a 0) $ DW.runSystem (DW.insertC e (T0 1)) w
    when (testBit a 1) $ DW.runSystem (DW.insertC e (T1 1)) w
    when (testBit a 2) $ DW.runSystem (DW.insertC e (T2 1)) w
    when (testBit a 3) $ DW.runSystem (DW.insertC e (T3 1)) w
    when (testBit a 4) $ DW.runSystem (DW.insertC e (T4 1)) w
    when (testBit a 5) $ DW.runSystem (DW.insertC e (T5 1)) w
    when (testBit a 6) $ DW.runSystem (DW.insertC e (T6 1)) w
  pure w

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- build
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  let step = DW.runSystem
        (DW.cmap (\(Position x y, Velocity vx vy) -> Position (x + vx) (y + vy)))
        w
  step
  ck <- DW.runSystem (DW.cfold (\acc (Position x _) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt nEntity step)
  let upd = minimum ts * fromIntegral nEntity
  printf "  fragmentation %6.3f ns/entity  (hits=%d, build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) nEntity bld upd ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): fragmentation 1.060"