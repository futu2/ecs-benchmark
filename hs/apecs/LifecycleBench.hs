{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @lifecycle@ scenario for apecs 0.10.1, on the default 'Map' store.
-- See @SparseBench.hs@ for why the uncached store is the one measured.
--
-- One semantic difference from olmecs and the Rust ECSs is worth stating: apecs
-- has no entity-id free list. @newEntity@ always takes the next id from its
-- counter, so the "respawn 5%" below grows the id space instead of reusing the
-- ids freed by @destroy@. That is apecs' design, not a shortcut here: there is
-- no API to return an id, and @destroy@ only clears components.
module Main (main) where

import Apecs
import Control.Monad (forM, forM_, replicateM)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import Text.Printf (printf)

newtype Scalar = Scalar Float deriving (Show)
instance Component Scalar where type Storage Scalar = Map Scalar

newtype Player = Player Bool deriving (Show)
instance Component Player where type Storage Player = Map Player

makeWorld "World" [''Scalar, ''Player]

nEntity, reps, nRuns :: Int
nEntity = 10000
reps = 20
nRuns = 5

timeIt :: IO a -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  _ <- act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

runCycle :: IO ()
runCycle = do
  w <- initWorld
  es <- runSystem
    ( forM [0 .. nEntity - 1] $ \i ->
        if i `mod` 2 == 0
          then newEntity (Scalar (fromIntegral i), Player True)
          else newEntity (Scalar (fromIntegral i))
    )
    w
  -- apecs destroys components one at a time, so a whole-entity despawn is two
  -- calls; both are safe on an entity that lacks the component.
  runSystem
    ( forM_ (take (nEntity `div` 10) es) $ \e -> do
        destroy e (Proxy @Scalar)
        destroy e (Proxy @Player)
    )
    w
  runSystem
    ( forM_ [nEntity .. nEntity + nEntity `div` 20 - 1] $ \i ->
        newEntity_ (Scalar (fromIntegral i))
    )
    w
  n <- runSystem (cfold (\acc (Scalar _) -> acc + (1 :: Int)) 0) w
  if n == nEntity - nEntity `div` 10 + nEntity `div` 20
    then pure ()
    else error ("lifecycle: unexpected live count " ++ show n)

main :: IO ()
main = do
  runCycle
  printf "entities: %d spawned, %d despawned, %d respawned per cycle\n"
    nEntity (nEntity `div` 10) (nEntity `div` 20)
  ts <- replicateM nRuns (timeIt (replicateM reps runCycle))
  printf "  lifecycle: %6.2f ns/entity/cycle  (ck=%d)\n"
    (minimum ts :: Double) (nEntity - nEntity `div` 10 + nEntity `div` 20 :: Int)
