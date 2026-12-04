{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @shapes-<width>@ scenario for apecs 0.10.1, on the default 'Map'
-- store. See @SparseBench.hs@ for why the uncached store is the one measured.
--
-- Three separate worlds, one per component width, so each row does only the
-- work its width implies — not 3000 entities with three pairs of components.
module Main (main) where

import Apecs
import Control.Monad (replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)
import System.Environment (getArgs)

newtype P2 = P2 (Float, Float) deriving (Show)
instance Component P2 where type Storage P2 = Map P2

newtype V2 = V2 (Float, Float) deriving (Show)
instance Component V2 where type Storage V2 = Map V2

newtype P4 = P4 (Float, Float, Float, Float) deriving (Show)
instance Component P4 where type Storage P4 = Map P4

newtype V4 = V4 (Float, Float, Float, Float) deriving (Show)
instance Component V4 where type Storage V4 = Map V4

newtype P8 = P8 (Float, Float, Float, Float, Float, Float, Float, Float) deriving (Show)
instance Component P8 where type Storage P8 = Map P8

newtype V8 = V8 (Float, Float, Float, Float, Float, Float, Float, Float) deriving (Show)
instance Component V8 where type Storage V8 = Map V8

makeWorld "World2" [''P2, ''V2]
makeWorld "World4" [''P4, ''V4]
makeWorld "World8" [''P8, ''V8]

nEntity, reps, nRuns :: Int
nEntity = 1000
reps = 200
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

run2 :: String -> World2 -> IO ()
run2 label w = do
  let step = runSystem (cmap (\(V2 (vx, vy), P2 (px, py)) -> P2 (px + vx, py + vy))) w
  step
  P2 (x, _) <- runSystem (get (Entity 0)) w
  printf "  %-8s after 1 join: [0,0]=%.0f\n" label x
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run4 :: String -> World4 -> IO ()
run4 label w = do
  let step = runSystem
               (cmap (\(V4 (a, b, c, d), P4 (x, y, z, w')) ->
                        P4 (x + a, y + b, z + c, w' + d))) w
  step
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

run8 :: String -> World8 -> IO ()
run8 label w = do
  let step = runSystem
               (cmap (\(V8 (a, b, c, d, e, f, g, h), P8 (x, y, z, w, p, q, r, s)) ->
                        P8 (x + a, y + b, z + c, w + d, p + e, q + f, r + g, s + h))) w
  step
  ts <- replicateM nRuns (timeIt step)
  printf "  %-8s %6.3f ns/visited\n" label (minimum ts :: Double)

build2 :: IO World2
build2 = do
  w <- initWorld2
  runSystem (replicateM_ nEntity (newEntity_ (P2 (0, 0), V2 (1, 0.5)))) w
  pure w

build4 :: IO World4
build4 = do
  w <- initWorld4
  runSystem (replicateM_ nEntity (newEntity_ (P4 (0, 0, 0, 0), V4 (1, 0.5, 1, 0.5)))) w
  pure w

build8 :: IO World8
build8 = do
  w <- initWorld8
  runSystem (replicateM_ nEntity (newEntity_ (P8 (0, 0, 0, 0, 0, 0, 0, 0), V8 (1, 0.5, 1, 0.5, 1, 0.5, 1, 0.5)))) w
  pure w

main :: IO ()
main = do
  as <- getArgs
  let which = case as of (x : _) -> x; _ -> "all"
      want l = which == "all" || which == l
  putStrLn "apecs 0.10.1 (Map store), 1000 entities, position += velocity:"
  if want "f32x2" then build2 >>= run2 "f32x2" else pure ()
  if want "f32x4" then build4 >>= run4 "f32x4" else pure ()
  if want "f32x8" then build8 >>= run8 "f32x8" else pure ()
