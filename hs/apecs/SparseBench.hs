{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @sparse-<pct>@ scenario for apecs 0.10.1.
--
-- apecs is the closest Haskell relative of olmecs: type-driven components, a
-- @System@ monad over an explicit world, and the same sparse/dense workload
-- this benchmark was built for. It is included as a *reference*, not as a
-- competitor — apecs is a mature library whose design predates olmecs.
--
-- One choice has to be stated plainly because it changes the answer: this
-- column uses apecs' default 'Apecs.Map' store for every component. apecs also
-- ships @Cache@\/@SCache@\/@UCache@, which are a tuning layer for dense data and
-- can be several times faster; they are not used here, because their capacity
-- is a compile-time constant per component and mixing them in would make each
-- row a different storage engine. The apecs project's own benchmark measures
-- both, and calls this uncached configuration \"raw\".
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)
import System.Environment (getArgs)

newtype Position = Position (Float, Float) deriving (Show)
instance Component Position where
  type Storage Position = Map Position

newtype Velocity = Velocity (Float, Float) deriving (Show)
instance Component Velocity where
  type Storage Velocity = Map Velocity

makeWorld "World" [''Position, ''Velocity]

worldSize, reps, nRuns :: Int
worldSize = 10000
reps = 200
nRuns = 5

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral visited

mkWorld :: Int -> IO World
mkWorld hits = do
  w <- initWorld
  runSystem
    ( forM_ [0 .. worldSize - 1] $ \i ->
        if i < hits
          then newEntity_ (Position (0, 0), Velocity (1, 0.5))
          else newEntity_ (Position (0, 0))
    )
    w
  pure w

runPct :: Int -> IO ()
runPct pct = do
  let hits = worldSize * pct `div` 100
  w <- mkWorld hits
  let step =
        runSystem
          (cmap (\(Velocity (vx, vy), Position (px, py)) ->
                   Position (px + vx, py + vy)))
          w
  step
  ck <- runSystem (cfold (\acc (Position (x, _)) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt hits step)
  printf "  sparse-%-4d %6.3f ns/visited  (hits=%d, checksum=%.0f)\n"
    pct (minimum ts :: Double) hits ck

main :: IO ()
main = do
  as <- getArgs
  let pcts = case as of
        [] -> [1, 10, 50, 90, 100]
        xs -> map read xs
  putStrLn "apecs 0.10.1 (Map store), 10000 entities, pos+vel query:"
  mapM_ runPct pcts
