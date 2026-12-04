{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | Entity-count scaling for apecs 0.10.1, on the default 'Map' store. See
-- @SparseBench.hs@ for why the uncached store is the one measured.
--
-- The sweep stops at 1 M. @Map@ is an 'Data.IntMap.Strict', one node per
-- component per entity; 64 M entities would need tens of gigabytes and a build
-- phase measured in minutes, which would say more about this machine's swap
-- than about apecs. The larger Rust and olmecs rows still show the cache
-- transition; the apecs column reports @n/a@ there rather than a number from a
-- different configuration.
module Main (main) where

import Apecs
import Control.Monad (replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)

newtype Position = Position (Float, Float) deriving (Eq, Show)
instance Component Position where type Storage Position = Map Position

newtype Velocity = Velocity (Float, Float) deriving (Show)
instance Component Velocity where type Storage Velocity = Map Velocity

makeWorld "World" [''Position, ''Velocity]

nRuns :: Int
nRuns = 3

-- | Keep the measured work bounded: apecs' per-entity cost is ~200 ns, so the
-- olmecs repetition budget would spend minutes on a single point.
repsFor :: Int -> Int
repsFor n = max 3 (min 200 (2_000_000 `div` max 1 n))

timeIt :: Int -> Int -> IO () -> IO Double
timeIt n reps act = do
  t0 <- Clock.getCurrentTime
  let loop !i | i >= reps = pure ()
               | otherwise = act >> loop (i + 1)
  loop 0
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral n

runOne :: Int -> IO Double
runOne n = do
  let reps = repsFor n
  w <- initWorld
  runSystem (replicateM_ n (newEntity_ (Position (0, 0), Velocity (1, 0.5)))) w
  let act = runSystem
              (cmap (\(Velocity (vx, vy), Position (px, py)) ->
                       Position (px + vx, py + vy))) w
  act
  p0 <- runSystem (get (Entity 0)) w
  if p0 == Position (1, 0.5) then pure () else error "scale: warm-up join did nothing"
  ts <- replicateM nRuns (timeIt n reps act)
  pure (minimum ts)

main :: IO ()
main = do
  putStrLn "apecs 0.10.1 (Map store), position += velocity, per-entity cost across sizes:"
  putStrLn ""
  printf "  %-10s %12s %10s\n" "entities" "ns/entity" "reps"
  mapM_
    ( \n -> do
        t <- runOne n
        printf "  %-10d %12.3f %10d\n" n (t :: Double) (repsFor n)
    )
    [1000, 10_000, 100_000, 1_000_000]
