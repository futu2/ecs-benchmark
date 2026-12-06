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

-- | The @random-access@ scenario for apecs 0.10.1, tuned.
--
-- See @SparseBench.hs@ for the rationale. This row is a single-entity @get@,
-- so the store choice matters even more than it does for bulk iteration: the
-- default 'Map' does one @IntMap@ lookup per read, while 'UCache' does one tag
-- read plus one vector index. The cache capacity is 131072 for 100000
-- entities (the next power of two), so the cache never spills to the backing
-- map during the measured loop.
--
-- The shuffled order and the entity-id table are identical to the olmecs
-- driver, so the two Haskell columns read the same ids in the same order. The
-- Rust drivers extract different bits from the same generator, so their
-- checksums are not comparable across languages.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Generic as G
import qualified Data.Vector.Generic.Mutable as GM
import qualified Data.Vector.Unboxed as U
import qualified Data.Vector.Unboxed.Mutable as UM
import Text.Printf (printf)

newtype Scalar = Scalar Float deriving (Show)
newtype instance U.Vector Scalar = V_Scalar (U.Vector Float)
newtype instance U.MVector s Scalar = MV_Scalar (U.MVector s Float)
deriving newtype instance GM.MVector U.MVector Scalar
deriving newtype instance G.Vector U.Vector Scalar
instance U.Unbox Scalar
instance Component Scalar where type Storage Scalar = UCache 131072 (Map Scalar)

makeWorld "World" [''Scalar]

nEntity, reps, nRuns :: Int
nEntity = 100000
reps = 20
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- getMonotonicTimeNSec
  replicateM_ reps act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral reps / fromIntegral nEntity

shuffle :: Int -> IO (UM.IOVector Int)
shuffle n = do
  v <- UM.generate n id
  let go !i !state
        | i <= 0 = pure ()
        | otherwise = do
            let state' = state * 6364136223846793005 + 1442695040888963407
                j = fromIntegral ((state' `div` 2097152) `mod` fromIntegral (i + 1))
            a <- UM.unsafeRead v i
            b <- UM.unsafeRead v j
            UM.unsafeWrite v i b
            UM.unsafeWrite v j a
            go (i - 1) state'
  go (n - 1) (0x5EED :: Int)
  pure v

main :: IO ()
main = do
  t0 <- getMonotonicTimeNSec
  w <- initWorld
  eids <- UM.new nEntity
  runSystem
    ( forM_ [0 .. nEntity - 1] $ \i -> do
        -- Dense ids in a fresh world: id == i, so the value goes in the spawn
        -- call instead of a second set. The old driver paid for both.
        e <- newEntity (Scalar (fromIntegral i))
        let Entity eid = e
        liftIO (UM.unsafeWrite eids i eid)
    )
    w
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  order <- shuffle nEntity
  printf "entities: %d, deterministic shuffle, %d reps\n" nEntity reps

  let lookupAll = do
        let go !i !acc
              | i >= nEntity = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- runSystem (get (Entity eid)) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ck <- lookupAll
  printf "  checksum %.0f (expect %.0f)\n" (ck :: Double)
         (fromIntegral (nEntity * (nEntity - 1) `div` 2) :: Double)
  ts <- replicateM nRuns (timeIt (lookupAll >> pure ()))
  let upd = minimum ts * fromIntegral nEntity
  printf "  getC via runSystem  %6.3f ns/lookup  (build=%.0f, update=%.0f)\n"
    (minimum ts :: Double) bld upd
