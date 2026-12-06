{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @random-write@ scenario: 100000 single-entity lookups by id, in a
-- deterministic shuffled order, each mutating the component.
--
-- Same workload as @random-access@, but a write (a) dirties the cache line and
-- (b) has to be inserted back. olmecs' game API has no mutable component
-- reference, so a write is 'getC' followed by 'insertC' of the modified value —
-- that is what a user writes, and it is reported per lookup.
module Main (main) where

import Control.Monad (forM_, replicateM)
import GHC.Clock (getMonotonicTimeNSec)
import qualified Data.Vector.Unboxed.Mutable as UM
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

newtype Scalar = Scalar Float deriving (Generic)

type World = DW.World '[Scalar]

nEntity, nRuns :: Int
nEntity = 100000
nRuns = 8

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- getMonotonicTimeNSec
  act
  t1 <- getMonotonicTimeNSec
  pure $ fromIntegral (t1 - t0)
       / fromIntegral nEntity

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
  w <- DW.newWorld @World 131072 nEntity
  eids <- UM.new nEntity
  forM_ [0 .. nEntity - 1] $ \i -> do
    -- Dense ids in a fresh world: the component carries its own id, in the
    -- spawn call. A placeholder + insert would double the reported build cost.
    e <- DW.runSystem (DW.spawn (Scalar (fromIntegral i))) w
    UM.unsafeWrite eids i (DW.unEntity e)
  t1 <- getMonotonicTimeNSec
  let bld = fromIntegral (t1 - t0) :: Double
  order <- shuffle nEntity
  let writeAll = do
        let go !i !acc
              | i >= nEntity = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- DW.runSystem (DW.getC (DW.Entity eid)) w
                  DW.runSystem (DW.insertC (DW.Entity eid) (Scalar (v + 1))) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ts <- replicateM nRuns (timeIt (writeAll >> pure ()))
  let checksum = do
        let go !i !acc
              | i >= 100 = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- DW.runSystem (DW.getC (DW.Entity eid)) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ck <- checksum
  printf "  checksum %.0f\n" (ck :: Double)
  let upd = minimum ts * fromIntegral nEntity
  printf "  random-write %6.3f ns/lookup  (build=%.0f, update=%.0f, checksum=%.0f)\n"
    (minimum ts :: Double) bld upd ck
  putStrLn "  reference (RESULTS.md): hecs random-write 15.371"